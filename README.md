# Release Flow Lab

A small FastAPI service used to demonstrate a protected, multi-environment Git release strategy with manual control: work merges into `rc/dv` (auto-deployed to dv), and promotion to QA, release tagging and the production deploy are manual GCP-DEPLOY runs executed by Cloud Build.

## Application

The FastAPI app exposes:

| Endpoint | Purpose |
|---|---|
| `GET /health` | Health check and service identity |
| `GET /version` | Version baked into the deployed image |
| `GET /greeting` | Example greeting endpoint |

### Run locally

Requirements: Python 3.13+ and [uv](https://docs.astral.sh/uv/).

```bash
uv sync --locked
uv run uvicorn app.main:app --reload
```

Then open `http://127.0.0.1:8000/docs` or test the endpoints:

```bash
curl http://127.0.0.1:8000/health
curl http://127.0.0.1:8000/version
curl http://127.0.0.1:8000/greeting
```

Run tests with:

```bash
uv run pytest -q
```

Build the container locally with:

```bash
docker build --build-arg APP_VERSION=local -t release-flow-lab:local .
docker run --rm -p 8000:8000 release-flow-lab:local
```

## Release flow

```text
feat/*, fix/* ...  --(PR)-->              rc/dv  -> dv (auto)
rc/dv  --(GCP-DEPLOY deploy-qa)-->        rc/qa  -> qa
rc/qa  --(GCP-DEPLOY release)-->          tag X.Y.Z on the QA-tested commit
X.Y.Z  --(GCP-DEPLOY deploy-pd, approval)-> pd, main fast-forwards to the tag
```

| Environment | Project | Deploy source |
|---|---|---|
| `dv` | `aminesedki-rf2-dv` | every branch/tag push, or GCP-DEPLOY `deploy-dv` |
| `qa` | `aminesedki-rf2-qa` | GCP-DEPLOY `deploy-qa` (`rc/qa`, fast-forwarded from `rc/dv`) |
| `pd` | `aminesedki-rf2-pd` | GCP-DEPLOY `deploy-pd` with a QA-tested stable tag (billing pending) |

GCP-DEPLOY is the only manual entry point; its GitHub job just dispatches a
Cloud Build webhook trigger in `aminesedki-rf2-devops`, where every check, git
operation (fast-forwards, tags, releases) and deploy runs. Each deploy ends with
a smoke test and a `deploy/<env>` commit status linking to the build log.
Images of stable versions are also tagged `app:X.Y.Z` for rollbacks.

Hotfixes go `hotfix/*` → PR into `rc/qa` → redeploy QA → release → deploy-pd,
then back-merge `rc/qa` into `rc/dv`. Details: [`docs/RELEASE_FLOW.md`](docs/RELEASE_FLOW.md).

### How to use GCP-DEPLOY

Run it from **Actions → GCP-DEPLOY → Run workflow**, choosing an `action` and a
`ref`. Until `main` has received its first fast-forward from `deploy-pd`, select
**`rc/dv` in "Use workflow from"** (that branch has the current workflow file).
Each case below also shows the CLI equivalent.

| Case | action | ref | Result |
|---|---|---|---|
| Preview a feature branch in dv | `deploy-dv` | `feat/my-change` | that branch deployed to dv |
| Redeploy dv from integration | `deploy-dv` | `rc/dv` (default) | rc/dv deployed to dv |
| Promote to QA | `deploy-qa` | `rc/dv` (default) | rc/qa fast-forwarded to rc/dv, deployed to qa |
| Redeploy QA as is / after a hotfix | `deploy-qa` | `rc/qa` | rc/qa deployed to qa, no branch move |
| Release (next SemVer) | `release` | *(empty)* | tag `X.Y.Z` + GitHub Release on the QA-tested rc/qa commit |
| Release with a forced version | `release` | `2.0.0` | same, with that version |
| Deploy to production | `deploy-pd` | `1.4.0` | waits for approval, deploys to pd, fast-forwards main |
| Roll back production | `deploy-pd` | an older `X.Y.Z` | not possible (main cannot go back): use `scripts/rollback.sh pd X.Y.Z` |

**1. Feature work → dv**

```bash
git switch -c feat/my-change origin/rc/dv
# commit, push, open a PR into rc/dv, merge it
```

Every push (feature branch or rc/dv) auto-deploys to dv. To deploy a specific
ref manually:

```bash
gh workflow run GCP-DEPLOY --ref rc/dv -f action=deploy-dv -f ref=feat/my-change
```

**2. rc/dv → QA**

```bash
gh workflow run GCP-DEPLOY --ref rc/dv -f action=deploy-qa -f ref=rc/dv
```

The build fast-forwards `rc/qa` to `rc/dv`, deploys it, runs the smoke test and
posts a `deploy/qa` status on the commit. It refuses (no merge, no force push)
if `rc/qa` has commits that are not in `rc/dv`.

**3. Release the tested commit**

```bash
gh workflow run GCP-DEPLOY --ref rc/dv -f action=release              # next version
gh workflow run GCP-DEPLOY --ref rc/dv -f action=release -f ref=2.0.0 # forced version
```

The build checks that the current `rc/qa` commit has a successful `deploy/qa`
status, computes the version from Conventional Commits since the last stable
tag (`feat` → MINOR, `fix`/other → PATCH, `!`/`BREAKING CHANGE` → MAJOR), then
pushes the tag and creates the GitHub Release. It refuses if QA has not passed,
if there is nothing new since the last tag, or if the tag already exists.

**4. Tag → production (approval)**

```bash
gh workflow run GCP-DEPLOY --ref rc/dv -f action=deploy-pd -f ref=1.4.0
# then approve the waiting build:
gcloud builds list --project aminesedki-rf2-devops --region europe-west9 --filter status=PENDING
gcloud builds approve <build-id> --project aminesedki-rf2-devops --region europe-west9
```

(or Cloud Build console → History → the pending build → Approve). After the
deploy and smoke test, `main` is fast-forwarded to the tag. It refuses if the
tag commit never passed QA or if `main` cannot fast-forward to it.

**5. Hotfix**

```bash
git switch -c hotfix/fix-login origin/rc/qa
# commit, push, PR hotfix/fix-login -> rc/qa, merge
gh workflow run GCP-DEPLOY --ref rc/dv -f action=deploy-qa -f ref=rc/qa
gh workflow run GCP-DEPLOY --ref rc/dv -f action=release
gh workflow run GCP-DEPLOY --ref rc/dv -f action=deploy-pd -f ref=<new X.Y.Z>
# finally PR rc/qa -> rc/dv with a merge commit (not squash)
```

**6. Rollback**

```bash
./scripts/rollback.sh pd 1.3.0   # redeploys image app:1.3.0, checks /version
```

**Following a run:** the Actions log prints the Cloud Build history link; when
the build ends, the commit shows a `deploy/<env>` status with the duration and
a link to the build log. A failed build posts no status: check the Cloud Build
history (`gcloud builds list --project aminesedki-rf2-devops --region europe-west9`).

CI also runs in Cloud Build (`cloudbuild-ci.yaml`): every PR gets one check, `ci-pr-release-flow-lab`, covering branch direction, PR title, pytest and terraform fmt/validate.

Cloud Monitoring checks `/health` every minute from three regions and emails the configured address if an environment is down for five minutes. Artifact Analysis vulnerability scanning is enabled for pushed images.

## Infrastructure

Terraform is split into two stacks:

- `infra/devops/`: one stack managing all environments from the devops project. It owns the central Terraform state bucket, Cloud Build triggers, build service accounts, log bucket, and manages the per-environment Artifact Registry repositories and cross-project IAM.
- `infra/app/`: one app stack per environment. It owns the environment's Cloud Run service, runtime service account and required APIs. Its state uses a per-environment prefix in the central devops bucket.

See [`infra/README.md`](infra/README.md) for bootstrap, backend and apply instructions. The operational guide is [`docs/RELEASE_FLOW.md`](docs/RELEASE_FLOW.md); the printable manual is [`docs/RELEASE_HANDBOOK.pdf`](docs/RELEASE_HANDBOOK.pdf).

## Useful links

- [Changelog](CHANGELOG.md)
- [Release flow guide](docs/RELEASE_FLOW.md)
- [Release handbook PDF](docs/RELEASE_HANDBOOK.pdf)
- [Infrastructure guide](infra/README.md)
