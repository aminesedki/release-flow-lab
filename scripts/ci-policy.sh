#!/bin/bash
# CI (Cloud Build PR trigger): branch direction + Conventional Commits PR title.
# PR builds get _HEAD_BRANCH, _BASE_BRANCH and _PR_NUMBER; push builds skip.
# rc/qa and main move by fast-forward from GCP-DEPLOY (deploy-qa, deploy-pd);
# PRs only bring work into rc/dv and hotfixes into rc/qa.
set -euo pipefail

head=${_HEAD_BRANCH:-}
base=${_BASE_BRANCH:-}
[[ -n $base ]] || { echo "not a PR build: policy skipped"; exit 0; }

refuse() { echo "error: $1" >&2; exit 1; }

slug='([A-Z]+[0-9]+-)?[a-z0-9]+(-[a-z0-9]+)*'
work="^(feat|fix|docs|chore|refactor|perf|ci|test|build)/${slug}$"

# --- branch policy
if [[ $base == rc/dv ]]; then
  if [[ $head =~ $work || $head == dependabot/* ]]; then echo "branch-policy: work branch -> rc/dv"
  elif [[ $head == rc/qa ]]; then echo "branch-policy: back-merge rc/qa -> rc/dv (use a merge commit)"
  else refuse "only feat/*, fix/*, docs/*, chore/*, refactor/*, perf/*, ci/*, test/* or build/* branches (or dependabot/*, or the rc/qa back-merge) may merge into rc/dv"
  fi
elif [[ $base == rc/qa ]]; then
  [[ $head =~ ^hotfix/${slug}$ ]] || refuse "only hotfix/* may merge into rc/qa (promotion from rc/dv is GCP-DEPLOY deploy-qa)"
  echo "branch-policy: hotfix -> rc/qa"
else
  refuse "PRs may only target rc/dv or rc/qa (main is fast-forwarded by GCP-DEPLOY deploy-pd)"
fi

# --- PR title (read from the API at build time: a title-only edit needs a re-run)
if [[ $head =~ ^(rc|hotfix|dependabot)/ ]]; then
  echo "pr-title: not checked for $head"; exit 0
fi
title=$(curl -fsS -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/${_GITHUB_OWNER}/${_GITHUB_REPO}/pulls/${_PR_NUMBER}" |
  sed -n 's/^  "title": "\(.*\)",$/\1/p' | head -1)
re='^(feat|fix|perf|refactor|chore|ci|docs|test|build)(\([a-z0-9-]+\))?!?: .+'
[[ $title =~ $re ]] || refuse "PR title must look like 'feat(scope): summary', got: $title"
echo "pr-title: ok ($title)"
