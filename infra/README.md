# Terraform infrastructure

The lab has a dedicated devops project (`aminesedki-rf2-devops`) and separate
application projects. The central state bucket is
`gs://aminesedki-rf2-devops-tfstate`.

```
infra/
├── devops/                         # one state; manages all configured envs
│   ├── provider.tf                 # backend: gs://aminesedki-rf2-devops-tfstate/devops
│   ├── main.tf                     # registries, Cloud Build, IAM, logs, monitoring
│   ├── terraform.tfvars            # currently dv + qa; pd block waits for billing
│   └── bootstrap/                  # one-time project + central state bucket
└── app/                            # one state per environment
    ├── provider.tf, variables.tf, main.tf, outputs.tf
    └── envs/{dv,qa,pd}/            # only backend.tf + terraform.tfvars
```

| Stack | Scope | Backend |
|---|---|---|
| `app` | Cloud Run API, runtime service account, Cloud Run service and public invoker | `gs://aminesedki-rf2-devops-tfstate/app/<env>` |
| `devops` | Artifact Registry repositories (per env), Cloud Build triggers/build SAs, cross-project IAM, central build logs, uptime checks and alerts | `gs://aminesedki-rf2-devops-tfstate/devops` |

## Bootstrap

The bootstrap state is local. It creates the devops project and central state bucket:

```bash
cd infra/devops/bootstrap
terraform init
terraform apply \
  -var=devops_project_id=aminesedki-rf2-devops \
  -var=billing_account=YOUR_BILLING_ACCOUNT_ID \
  -var=org_id=YOUR_ORG_ID
```

## Apply an app environment

Run from `infra/app`; the environment directory supplies only its backend and variables:

```bash
terraform init -reconfigure -backend-config=envs/dv/backend.tf
terraform plan -var-file=envs/dv/terraform.tfvars
terraform apply -var-file=envs/dv/terraform.tfvars
```

Repeat for `qa` and `pd`. **pd is currently configured but inactive until its GCP
project is billing-enabled.** When billing is ready, add pd to
`infra/devops/terraform.tfvars` and apply the devops stack.

## Apply the devops stack

The devops root manages all enabled environments in one state. It reads the app
outputs through `terraform_remote_state`, so apply the app stack first:

```bash
cd infra/devops
terraform init -reconfigure
terraform plan -var-file=terraform.tfvars
terraform apply -var-file=terraform.tfvars
```

Cloud Build runs in the devops project. The repository must be connected there
once through Cloud Build > Triggers > Connect repository. Build logs are stored
in `gs://cloudbuild-logs-aminesedki-rf2-devops`.

## Pipeline model

- dv: any branch or tag push builds and deploys (`deploy-*-dv`, `release-*-dv`).
- Manual triggers `manual-release-flow-lab-<env>` (GCP-DEPLOY), whose
  behavior comes from `manual_mode` in `terraform.tfvars`:
  `any` (dv), `promote` (qa: fast-forward rc/qa to rc/dv, deploy), `release`
  (pd: QA-tested stable tag, approval, deploy the QA image by digest via
  `image_source = "qa"`, fast-forward main).
- `release-tag-release-flow-lab` (GCP-DEPLOY release) tags the QA-tested rc/qa
  commit and its QA image `X.Y.Z`; its service account has no deploy permissions.
- pd waits for billing; re-add the commented `pd` block in `terraform.tfvars`.

GCP-DEPLOY authenticates with Workload Identity Federation: pool `github`,
provider `github-actions` (only the `gcp-deploy.yml` workflow of this repo), as
`gh-release-flow-lab-dispatch`, which can run the manual triggers (acting as
their build SAs) and read builds and logs. GitHub variables: `GCP_WIF_PROVIDER`
and `GCP_DISPATCH_SA` (outputs `wif_provider`, `dispatch_sa`); no secrets. The
builds use the
`github-token` Secret Manager secret (admin token: it pushes rc/qa and main
fast-forwards past the rulesets, tags and releases).
