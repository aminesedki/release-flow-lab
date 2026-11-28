# Release flow

```
any branch/tag -> dv; candidate tag -> qa; stable tag X.Y.Z -> pd
```

## Deploy paths

Any branch or tag push builds and deploys to dv. A candidate tag such as
`1.4.0-rc.1` builds and deploys to QA only if its commit is reachable from
`rc/qa` or `main`. Stable numeric tags (`1.4.0`, no `v` prefix) deploy to pd
when its billing link is available. Every deployment runs a smoke test
(`scripts/cb-smoke.sh`) that checks `/health` and `/version`.

## Monitoring

Each environment has a Cloud Monitoring uptime check on `/health` (60 s
interval, 3 regions) and an email alert for 5 minutes of failed checks.
Artifact Analysis vulnerability scanning is enabled for images pushed to the
environment registries (`containerscanning` API).

## Tooling

- `./scripts/release.sh --dry-run` — preview the computed version and changelog
  without committing or tagging.
- `./scripts/rollback.sh <dv|qa|pd> <X.Y.Z>` — roll an environment to a
  released image `app:X.Y.Z` and verify `/version`.
- Terraform static checks run on PRs touching `infra/**`:
  `terraform fmt -check -recursive` + `terraform validate` per stack
  (no cloud credentials in CI; applies stay human-run).

## Branches

| Branch       | Role                                    | Deployed to | Cloud Build trigger |
|--------------|-----------------------------------------|-------------|---------------------|
| `rc/dv`      | integration of work branches            | dv          | push to `rc/dv`     |
| `rc/qa`      | QA staging / promotion branch           | qa          | QA candidate tags only |
| `main`       | production release source               | pd          | stable tags `X.Y.Z` only |
| `hotfix/*`   | urgent fixes proposed directly to main  | none directly | merged to main, then released by tag |

## Merge rules (enforced by CI + GitHub rulesets)

| Into   | Allowed from |
|--------|--------------|
| `rc/dv`| `feat/*`, `fix/*`, `docs/*`, `chore/*`, `refactor/*`, `perf/*`, `ci/*`, `test/*`, `build/*`, `dependabot/*` |
| `rc/qa`| `rc/dv` only |
| `main` | `rc/qa` only (plus `hotfix/*`) |

- PR titles follow Conventional Commits: `feat(scope): summary`
- 1 approving review, stale review dismissal, no force push
- CI must pass (`branch-policy`, `pr-title`, `tests`)

## Versions and tags

Stable release tags are `MAJOR.MINOR.PATCH`; QA candidate tags are
`MAJOR.MINOR.PATCH-rc.N` (neither uses a `v` prefix):

- `BREAKING CHANGE` or `!` → bump MAJOR
- `feat:` → bump MINOR
- anything else (`fix:`, `docs:`, `chore:`, ...) → bump PATCH

The bump considers all commits since the previous stable tag. If an unreleased
`feat:` is already on `main`, a hotfix release can still be a MINOR bump rather
than a PATCH bump.

### Releasing

For a local full release from `main`, with an up-to-date clean tree:

```bash
./scripts/release.sh            # computes next version from commits
./scripts/release.sh 1.2.3      # or force a version
```

The local script:

1. computes the next semver from Conventional Commits since the last tag
2. updates `pyproject.toml`, `uv.lock` and `CHANGELOG.md`
3. creates annotated stable tag `X.Y.Z` on `main` and pushes
4. creates the GitHub Release with the changelog section as notes

The local script does not verify QA. For the gated path, use the manual
**Release tag generator** workflow from the Actions tab on `main`, after QA
passes and the candidate commit has been promoted into `main`. Supply the QA
candidate tag; the workflow verifies its successful QA check and main ancestry,
calculates the next stable version from existing tags/commits, and creates the
no-v stable tag and GitHub Release. It does not run automatically. Release tags
cannot be deleted through normal pushes.

### QA candidate tags and manual release generation

Create a candidate tag on a commit reachable from `rc/qa` or `main`:

```bash
git tag -a 1.4.0-rc.1 <commit-sha> -m "QA candidate 1.4.0-rc.1"
git push origin 1.4.0-rc.1
```

The candidate deploys to dv and QA. The QA pipeline validates that the tag's
commit is reachable from `rc/qa` or `main`. After QA passes, promote the
candidate through `rc/qa` into `main`, then manually run **Release tag
generator** from the Actions tab on `main` with the candidate tag. It verifies
QA success and main ancestry before calculating the next stable version.

## Hotfixes

Bypass the rc chain for urgent fixes:

1. `git switch -c hotfix/<ticket>-<desc> main`
2. commit the fix (+ test updates), push, PR `hotfix/*` -> `main`
   (the only allowed targets for `hotfix/*` are `main`)
3. after CI passes and merge: run the manual Release tag generator — a `fix:` bumps PATCH
   when there are no unreleased `feat:` or breaking commits since the last tag;
   tag and release to `pd`

## Rollback

Release images are pushed twice: `app:<short-sha>` and `app:<X.Y.Z>` (tag
builds). `APP_VERSION` is baked into the image, so a rollback reports the
rolled-back version.

```bash
# roll pd back to a previous release
gcloud run deploy release-flow-lab \
  --image europe-west9-docker.pkg.dev/aminesedki-rf2-pd/release-flow-lab-images/app:X.Y.Z \
  --project aminesedki-rf2-pd --region europe-west9

# list available versions
gcloud artifacts docker images list \
  europe-west9-docker.pkg.dev/aminesedki-rf2-pd/release-flow-lab-images/app \
  --include-tags --project aminesedki-rf2-pd
```

Roll forward by re-deploying the newer `app:X.Y.Z` image. Never
`terraform apply` the app stack to change images — Cloud Build owns them
(terraform ignores the image field).
