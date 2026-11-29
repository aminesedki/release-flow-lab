#!/bin/sh
# CI: terraform fmt + validate of both stacks (no backend, no credentials).
set -eu
terraform -chdir=infra fmt -check -recursive
for stack in app devops; do
  terraform -chdir="infra/$stack" init -backend=false -input=false >/dev/null
  terraform -chdir="infra/$stack" validate -no-color
done
