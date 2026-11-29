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
