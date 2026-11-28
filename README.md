# Release Flow Lab

A small FastAPI service used to demonstrate a protected, multi-environment Git release strategy. Branch/tag pushes preview in development, QA candidate tags test selected commits, and stable tags release to production when pd billing is enabled.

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
any branch/tag -> dv; QA candidate tag -> qa; stable tag X.Y.Z -> pd

hotfix/* ---------------------------------------------------------------------> main
```

| Environment | Project | Deploy source |
|---|---|---|
| `dv` | `aminesedki-rf2-dv` | any branch or tag |
| `qa` | `aminesedki-rf2-qa` | candidate tags `MAJOR.MINOR.PATCH-rc.N` from `rc/dv` or `main` |
| `pd` | `aminesedki-rf2-pd` | stable tag `MAJOR.MINOR.PATCH` only (billing pending) |

Changes are integrated through PRs. Any branch or tag push can preview in dv; PR checks enforce branch direction, conventional titles and tests. Candidate tags can be created on commits reachable from `rc/dv` or `main` and deploy to QA. `main` accepts promotion PRs from `rc/qa` or urgent `hotfix/*` branches.

Preview a local release from clean, up-to-date `main`:

```bash
./scripts/release.sh --dry-run  # preview without changing files
./scripts/release.sh          # calculate the next SemVer version
./scripts/release.sh 1.3.0    # or specify a version explicitly
```

The local script updates `CHANGELOG.md`, `pyproject.toml` and `uv.lock`, then creates an annotated stable `X.Y.Z` tag and GitHub Release. `feat` bumps MINOR, `fix` and maintenance changes bump PATCH, and `BREAKING CHANGE` bumps MAJOR. For controlled releases, manually run Release tag generator from Actions after the QA candidate passes and its commit is on `main`.

For urgent production fixes, branch from `main` as `hotfix/<ticket>-<desc>`, PR into `main`, merge, then run the release script. Merge the fix back into the normal release flow afterward.

### Build and deployment visibility

Cloud Build runs in the dedicated `aminesedki-rf2-devops` project. The dv trigger builds and pushes images for any branch or tag. A candidate tag such as `1.4.0-rc.1` deploys to QA only if its commit is reachable from `rc/dv` or `main`. After QA passes and the candidate is promoted through `rc/qa` into `main`, manually dispatch Release tag generator to create a stable `1.4.0` tag (no `v` prefix). Stable tags deploy to pd when pd billing is enabled. Every deployment runs smoke checks against `/health` and `/version`.

Each build appears as a native GitHub check run with status, start/end times, build-log output and a Cloud Build console link. The GitHub Deployments page mirrors those check runs with status, live service URL and build link. Release images are tagged `app:X.Y.Z` to support rollbacks.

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
