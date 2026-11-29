# Release flow

```text
feat/*, fix/* ...  --(PR, manual merge)-->  rc/dv     -> dv (auto on every push)
rc/dv              --(GCP-DEPLOY deploy-qa)-->  rc/qa -> qa  (fast-forward + deploy)
rc/qa              --(GCP-DEPLOY release)-->  tag X.Y.Z on the QA-tested commit
tag X.Y.Z          --(GCP-DEPLOY deploy-pd, approval)-->  pd, then main fast-forwards to the tag
```

Everything after the PR merge is a manual **GCP-DEPLOY** run (Actions tab).
The GitHub job authenticates with Workload Identity Federation (no keys), starts
a manual Cloud Build trigger in
`aminesedki-rf2-devops`; all checks, git operations and deploys run in Cloud
Build (`infra/devops/main.tf`, `scripts/cb-*.sh`).

## GCP-DEPLOY actions

| action      | ref                          | Cloud Build does |
|-------------|------------------------------|------------------|
| `deploy-dv` | any branch or tag (default `rc/dv`) | deploy that ref to dv |
| `deploy-qa` | `rc/dv` (default)            | fast-forward `rc/qa` to `rc/dv`, deploy `rc/qa` to qa |
|             | `rc/qa`                      | redeploy `rc/qa` as is (after a hotfix) |
| `release`   | optional `X.Y.Z` override    | tag the current `rc/qa` commit `X.Y.Z` + GitHub Release |
| `deploy-pd` | stable tag `X.Y.Z`           | wait for approval, deploy to pd, fast-forward `main` to the tag |

Gates:

- **deploy-qa** refuses when `rc/qa` has commits that are not in `rc/dv`
  (a hotfix that was not back-merged): no merge, no force push.
- **release** requires a successful `deploy/qa` commit status on the `rc/qa`
  commit, i.e. that exact commit was deployed to QA and passed the smoke test.
  The version is computed from Conventional Commits since the last stable tag.
- **deploy-pd** requires a stable tag whose commit has a successful
  `deploy/qa` status and that `main` can fast-forward to. The build waits for
  approval (Cloud Build console > History > Approve, or
  `gcloud builds approve <build-id> --project aminesedki-rf2-devops --region europe-west9`).

Guards against a wrong branch or workflow:

- GCP-DEPLOY must run from `main` (source of truth): the Workload Identity
  provider only accepts `gcp-deploy.yml@refs/heads/main`, so a workflow edited
  on another branch cannot authenticate.
- The builds run the gate scripts fetched from `main` (`/workspace/scripts`),
  never the scripts of the ref being deployed.
- Mode, projects and images are fixed in each trigger: a run can only choose
  the ref (or the release version), and the gates validate it.

Every deploy ends with a smoke test (`scripts/cb-smoke.sh`: `/health` +
`/version`) and, for GCP-DEPLOY builds, a `deploy/<env>` commit status with the
duration and a Cloud Build log link. If a step fails, no status is posted.

## Branches

| Branch     | Role                         | Moves by |
|------------|------------------------------|----------|
| `rc/dv`    | integration of work branches | PR merge |
| `rc/qa`    | what is (or was last) in QA  | GCP-DEPLOY deploy-qa fast-forward, or hotfix PR |
| `main`     | what is in production        | GCP-DEPLOY deploy-pd fast-forward only |
| `hotfix/*` | urgent fixes                 | PR into `rc/qa` |

History stays linear: `main` ⊆ `rc/qa` ⊆ `rc/dv`.

## Merge rules (Cloud Build CI + GitHub rulesets)

| Into    | Allowed from |
|---------|--------------|
| `rc/dv` | `feat/*`, `fix/*`, `docs/*`, `chore/*`, `refactor/*`, `perf/*`, `ci/*`, `test/*`, `build/*`, `dependabot/*`, `rc/qa` (back-merge) |
| `rc/qa` | `hotfix/*` only |
| `main`  | no PRs |

- PR titles follow Conventional Commits: `feat(scope): summary`
- 1 approving review, stale review dismissal, no force push
- CI must pass: check `ci-pr-release-flow-lab (aminesedki-rf2-devops)`

## CI (Cloud Build)

Nothing runs on GitHub runners except GCP-DEPLOY, which starts and follows Cloud Build.
`cloudbuild-ci.yaml` runs in the devops project:

| Trigger | When | Steps |
|---|---|---|
| `ci-pr-release-flow-lab` | every PR push | branch policy + PR title (`scripts/ci-policy.sh`), pytest, terraform fmt/validate |
| `ci-push-release-flow-lab` | push to `rc/dv`, `rc/qa`, `main` | pytest, terraform fmt/validate |

The PR title is read from the API when the build runs: after editing only the
title, re-run the check (push a commit, or Cloud Build console → Rebuild).

## Versions and tags

Stable release tags are `MAJOR.MINOR.PATCH`, no `v` prefix (legacy `v` tags
are still read when computing the next version):

- `BREAKING CHANGE` or `!` → bump MAJOR
- `feat:` → bump MINOR
- anything else (`fix:`, `docs:`, `chore:`, ...) → bump PATCH

QA builds report `0.0.0-qa.<sha>` on `/version`, dv builds `0.0.0-dev.<sha>`
(or the ref name for GCP-DEPLOY), pd the tag. Release tags cannot be deleted.

## Hotfixes

1. `git switch -c hotfix/<ticket>-<desc> origin/rc/qa`
2. commit the fix, PR `hotfix/*` → `rc/qa`, merge
3. GCP-DEPLOY `deploy-qa` with ref `rc/qa` (redeploy QA)
4. GCP-DEPLOY `release`, then `deploy-pd` with the new tag
5. PR `rc/qa` → `rc/dv` with a **merge commit** (not squash), so the next
   `deploy-qa` can fast-forward again

## Monitoring

Each environment has a Cloud Monitoring uptime check on `/health` (60 s
interval, 3 regions) and an email alert for 5 minutes of failed checks.
Artifact Analysis vulnerability scanning is enabled for pushed images.

## Rollback

Build once: every GCP-DEPLOY build also tags its image `sha-<commit>`. The
`release` step tags the QA image of the released commit `app:X.Y.Z` (qa
registry), and `deploy-pd` deploys that exact image by digest, setting
`APP_VERSION=X.Y.Z` on the revision (the image itself carries the QA version).
`rollback.sh` deploys a release image by digest and sets `APP_VERSION` the same
way; dv/qa deploys drop the override, so they report the version baked in.

```bash
./scripts/rollback.sh <dv|qa|pd> <X.Y.Z>
```

Never `terraform apply` the app stack to change images: Cloud Build owns them
(terraform ignores the image field).
