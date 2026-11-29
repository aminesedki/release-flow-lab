# ------------------------------------------------------------------
# Environments and app outputs (remote state, central bucket)
# ------------------------------------------------------------------
data "terraform_remote_state" "app" {
  for_each = var.envs

  backend = "gcs"
  config = {
    bucket = "${var.devops_project_id}-tfstate"
    prefix = "app/${each.key}"
  }
}

locals {
  app = {
    for env, state in data.terraform_remote_state.app : env => state.outputs.app[env]
  }

  # public host of each environment service (for uptime checks)
  run_hosts = {
    for env, state in data.terraform_remote_state.app :
    env => regex("https://([^/]+)", state.outputs.cloud_run_urls[env])[0]
  }
}

# ------------------------------------------------------------------
# APIs (devops project + artifactregistry in the env projects)
# ------------------------------------------------------------------
resource "google_project_service" "devops_apis" {
  for_each = toset([
    "cloudbuild.googleapis.com",
    "artifactregistry.googleapis.com",
    "iam.googleapis.com",
    "secretmanager.googleapis.com",
  ])

  project            = var.devops_project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_project_service" "env_ar_api" {
  for_each = var.envs

  project            = each.value.project_id
  service            = "artifactregistry.googleapis.com"
  disable_on_destroy = false
}

# automatic vulnerability scanning of every pushed image
resource "google_project_service" "env_scanning_api" {
  for_each = var.envs

  project            = each.value.project_id
  service            = "containerscanning.googleapis.com"
  disable_on_destroy = false
}

# ------------------------------------------------------------------
# Artifact Registry: one repo per env project, managed from devops
# ------------------------------------------------------------------
resource "google_artifact_registry_repository" "app" {
  for_each = var.envs

  project       = each.value.project_id
  location      = var.region
  repository_id = "${var.app_name}-images"
  format        = "DOCKER"
  description   = "Docker images for ${var.app_name} (${each.key})"

  depends_on = [google_project_service.env_ar_api]
}

# ------------------------------------------------------------------
# Cloud Build log bucket (devops project)
# ------------------------------------------------------------------
resource "google_storage_bucket" "cb_logs" {
  name          = "cloudbuild-logs-${var.devops_project_id}"
  project       = var.devops_project_id
  location      = var.region
  storage_class = "STANDARD"

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"

  lifecycle_rule {
    condition {
      age = 30
    }
    action {
      type = "Delete"
    }
  }

  depends_on = [google_project_service.devops_apis]
}

# ------------------------------------------------------------------
# Build service accounts (devops project, one per env)
# ------------------------------------------------------------------
resource "google_service_account" "build" {
  for_each = var.envs

  project      = var.devops_project_id
  account_id   = "cb-${var.app_name}-${each.key}"
  display_name = "${var.app_name} build/deploy (${each.key})"
}

# Cloud Build writes the build logs to the dedicated bucket
resource "google_storage_bucket_iam_member" "cb_logs" {
  for_each = var.envs

  bucket = google_storage_bucket.cb_logs.name
  role   = "roles/storage.admin"
  member = "serviceAccount:${google_service_account.build[each.key].email}"
}

# Cloud Build itself logs build metadata in its own project
resource "google_project_iam_member" "build_logwriter" {
  for_each = var.envs

  project = var.devops_project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.build[each.key].email}"
}

# Deploys into the env project: manage the env Cloud Run service (run.admin
# covers run.deploy, revisions, IAM policy of the service)
resource "google_project_iam_member" "build_run_admin" {
  for_each = var.envs

  project = each.value.project_id
  role    = "roles/run.admin"
  member  = "serviceAccount:${google_service_account.build[each.key].email}"
}

# gcloud calls of the build are billed to the env project
resource "google_project_iam_member" "build_quota" {
  for_each = var.envs

  project = each.value.project_id
  role    = "roles/serviceusage.serviceUsageConsumer"
  member  = "serviceAccount:${google_service_account.build[each.key].email}"
}

# A rollout runs the revision as the env runtime SA
resource "google_service_account_iam_member" "build_actas_runtime" {
  for_each = var.envs

  service_account_id = "projects/${each.value.project_id}/serviceAccounts/${local.app[each.key].runtime_sa}"
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.build[each.key].email}"
}

data "google_project" "devops" {
  project_id = var.devops_project_id
}

data "google_project" "envs" {
  for_each = var.envs

  project_id = each.value.project_id
}

# ------------------------------------------------------------------
# Registry IAM: authoritative policy per registry (no per-member races)
# The build SA writes images; the runtime SA and Cloud Run service agent read them.
# ------------------------------------------------------------------
data "google_iam_policy" "registry" {
  for_each = var.envs

  binding {
    role    = "roles/artifactregistry.writer"
    members = ["serviceAccount:${google_service_account.build[each.key].email}"]
  }

  # the release SA tags tested images X.Y.Z in the promote (qa) registry
  dynamic "binding" {
    for_each = each.key == local.promote_env ? [1] : []
    content {
      role    = "roles/artifactregistry.writer"
      members = ["serviceAccount:${google_service_account.release.email}"]
    }
  }

  binding {
    role = "roles/artifactregistry.reader"
    members = concat(
      [
        "serviceAccount:${local.app[each.key].runtime_sa}",
        "serviceAccount:service-${data.google_project.envs[each.key].number}@serverless-robot-prod.iam.gserviceaccount.com",
      ],
      # envs deploying this env's images (image_source): their build SA,
      # runtime SA and Cloud Run service agent pull from here
      flatten([
        for env, e in var.envs : [
          "serviceAccount:${google_service_account.build[env].email}",
          "serviceAccount:${local.app[env].runtime_sa}",
          "serviceAccount:service-${data.google_project.envs[env].number}@serverless-robot-prod.iam.gserviceaccount.com",
        ] if e.image_source == each.key
      ]),
    )
  }
}

locals {
  # the env whose manual mode is "promote" (qa): its registry holds the
  # tested images that releases tag and pd deploys
  promote_env = one([for env, e in var.envs : env if e.manual_mode == "promote"])

  registry_path = {
    for env, e in var.envs :
    env => "${var.region}-docker.pkg.dev/${e.project_id}/${google_artifact_registry_repository.app[env].repository_id}"
  }
}

# Artifact Registry calls of the builds are billed to the env project
resource "google_project_iam_member" "release_quota" {
  project = var.envs[local.promote_env].project_id
  role    = "roles/serviceusage.serviceUsageConsumer"
  member  = "serviceAccount:${google_service_account.release.email}"
}

resource "google_project_iam_member" "build_quota_source" {
  for_each = { for env, e in var.envs : env => e if e.image_source != null }

  project = var.envs[each.value.image_source].project_id
  role    = "roles/serviceusage.serviceUsageConsumer"
  member  = "serviceAccount:${google_service_account.build[each.key].email}"
}

resource "google_artifact_registry_repository_iam_policy" "app" {
  for_each = var.envs

  project     = each.value.project_id
  location    = var.region
  repository  = google_artifact_registry_repository.app[each.key].repository_id
  policy_data = data.google_iam_policy.registry[each.key].policy_data
}

# ------------------------------------------------------------------
# Automatic Cloud Build triggers (dv only: every branch and tag push)
# ------------------------------------------------------------------
resource "google_cloudbuild_trigger" "branch" {
  # pd (prod) deploys tagged releases only: watch_branch = false there
  for_each = { for env, e in var.envs : env => e if e.watch_branch }

  project         = var.devops_project_id
  name            = "deploy-${var.app_name}-${each.key}"
  description     = "Deploys ${var.app_name} to ${each.key} on each push to ${each.value.branch}"
  location        = var.region
  service_account = google_service_account.build[each.key].id

  github {
    owner = var.github_owner
    name  = var.github_repo

    push {
      branch = "^${each.value.branch}$"
    }
  }

  filename = "cloudbuild.yaml"

  # the build output shows on the commit check (logs + console link)
  include_build_logs = "INCLUDE_BUILD_LOGS_WITH_STATUS"

  substitutions = {
    _ENV           = each.key
    _SERVICE       = local.app[each.key].service
    _PROJECT       = each.value.project_id
    _REGION        = var.region
    _REGISTRY_HOST = "${var.region}-docker.pkg.dev/${each.value.project_id}"
    _REPO          = google_artifact_registry_repository.app[each.key].repository_id
    _RUNTIME_SA    = local.app[each.key].runtime_sa
    _LOGS_BUCKET   = google_storage_bucket.cb_logs.url
    _GITHUB_OWNER  = var.github_owner
    _GITHUB_REPO   = var.github_repo
  }

  tags = ["cd", each.key]

  depends_on = [google_project_service.devops_apis]
}

# Optional tag trigger (envs with watch_tags; dv: any tag)
resource "google_cloudbuild_trigger" "tags" {
  for_each = { for env, e in var.envs : env => e if e.watch_tags }

  project         = var.devops_project_id
  name            = "release-${var.app_name}-${each.key}"
  description     = "Releases ${var.app_name} to ${each.key} on each semver tag"
  location        = var.region
  service_account = google_service_account.build[each.key].id

  github {
    owner = var.github_owner
    name  = var.github_repo

    push {
      tag = each.value.tag_pattern != null ? each.value.tag_pattern : "^[0-9]+\\.[0-9]+\\.[0-9]+$"
    }
  }

  filename = "cloudbuild.yaml"

  # the build output shows on the commit check (logs + console link)
  include_build_logs = "INCLUDE_BUILD_LOGS_WITH_STATUS"

  substitutions = {
    _ENV           = each.key
    _SERVICE       = local.app[each.key].service
    _PROJECT       = each.value.project_id
    _REGION        = var.region
    _REGISTRY_HOST = "${var.region}-docker.pkg.dev/${each.value.project_id}"
    _REPO          = google_artifact_registry_repository.app[each.key].repository_id
    _RUNTIME_SA    = local.app[each.key].runtime_sa
    _LOGS_BUCKET   = google_storage_bucket.cb_logs.url
    _GITHUB_OWNER  = var.github_owner
    _GITHUB_REPO   = var.github_repo
  }

  tags = ["release", each.key]

  depends_on = [google_project_service.devops_apis]
}

# ------------------------------------------------------------------
# Monitoring: uptime check + alert per environment
# ------------------------------------------------------------------
resource "google_project_service" "env_monitoring_api" {
  for_each = var.envs

  project            = each.value.project_id
  service            = "monitoring.googleapis.com"
  disable_on_destroy = false
}

resource "google_monitoring_notification_channel" "email" {
  for_each = var.envs

  project      = each.value.project_id
  display_name = "Release flow on-call email (${each.key})"
  type         = "email"
  labels = {
    email_address = var.alert_email
  }
}

resource "google_monitoring_uptime_check_config" "env" {
  for_each = var.envs

  project      = each.value.project_id
  display_name = "release-flow-lab-${each.key}"
  period       = "60s"
  timeout      = "10s"

  http_check {
    path         = "/health"
    port         = 443
    use_ssl      = true
    validate_ssl = true
  }

  monitored_resource {
    type = "uptime_url"
    labels = {
      host       = local.run_hosts[each.key]
      project_id = each.value.project_id
    }
  }

  selected_regions = ["EUROPE", "USA", "ASIA_PACIFIC"]

  depends_on = [google_project_service.env_monitoring_api]
}

resource "google_monitoring_alert_policy" "env_uptime" {
  for_each = var.envs

  project      = each.value.project_id
  display_name = "release-flow-lab ${each.key}: service down"
  combiner     = "OR"

  conditions {
    display_name = "Uptime check failing for 5 minutes"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND resource.label.host=\"${local.run_hosts[each.key]}\""
      comparison      = "COMPARISON_LT"
      threshold_value = 0.99
      duration        = "300s"
      aggregations {
        alignment_period   = "300s"
        per_series_aligner = "ALIGN_FRACTION_TRUE"
      }
    }
  }

  notification_channels = [google_monitoring_notification_channel.email[each.key].id]
  documentation {
    content   = "The /health endpoint of release-flow-lab (${each.key}) is failing. Check the Cloud Run service: https://console.cloud.google.com/run/detail/europe-west9/release-flow-lab?project=${each.value.project_id}"
    mime_type = "text/markdown"
  }

  depends_on = [google_project_service.env_monitoring_api]
}

# ------------------------------------------------------------------
# Manual deploys: manual triggers per environment, run by GCP-DEPLOY through
# Workload Identity Federation (gcloud builds triggers run, _GIT_REF
# substitution selects the branch or tag); the env's manual_mode
# decides what the build does with it (scripts/cb-prepare.sh):
#   dv any     -> deploy the ref as is
#   qa promote -> fast-forward rc/qa to rc/dv (or redeploy rc/qa), deploy rc/qa
#   pd release -> QA-tested stable tag only, approval, deploy the QA image
#                 (build once, by digest), fast-forward main
# GitHub token (Secret Manager, created outside Terraform): clones, branch
# fast-forwards, tags, releases and commit statuses from the builds
resource "google_secret_manager_secret_iam_member" "github_token" {
  for_each = merge(
    { for env, sa in google_service_account.build : env => sa.email },
    { release = google_service_account.release.email },
  )

  project   = var.devops_project_id
  secret_id = "github-token"
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${each.value}"
}

locals {
  # step 1 of every manual build: authenticated full clone, then check out the
  # requested ref (tag, remote branch or commit) detached
  clone_script = <<-EOT
    set -euo pipefail
    date +%s > /workspace/build_start
    git clone --quiet "https://x-access-token:$$GITHUB_TOKEN@github.com/${var.github_owner}/${var.github_repo}.git" /workspace/repo
    cd /workspace/repo
    git fetch --quiet --tags --force origin
    sha=$$(git rev-parse --verify -q "refs/tags/$$GIT_REF^{commit}" \
      || git rev-parse --verify -q "refs/remotes/origin/$$GIT_REF^{commit}" \
      || git rev-parse --verify -q "$$GIT_REF^{commit}") \
      || { echo "unknown ref: $$GIT_REF"; exit 1; }
    git checkout --quiet --detach "$$sha"
    echo "ref $$GIT_REF -> $$sha"
  EOT
}

resource "google_cloudbuild_trigger" "manual" {
  for_each = var.envs

  project         = var.devops_project_id
  name            = "manual-${var.app_name}-${each.key}"
  description     = "GCP-DEPLOY ${each.key} (${each.value.manual_mode})"
  location        = var.region
  service_account = google_service_account.build[each.key].id

  # manual trigger: started by GCP-DEPLOY. The fetched source is main (source
  # of truth): every step runs the reviewed scripts from /workspace/scripts,
  # while the app code to deploy is cloned from the requested ref.
  source_to_build {
    uri       = "https://github.com/${var.github_owner}/${var.github_repo}"
    ref       = "refs/heads/main"
    repo_type = "GITHUB"
  }

  approval_config {
    approval_required = each.value.approval
  }

  build {
    logs_bucket = google_storage_bucket.cb_logs.url

    # clone + gate (mode-specific checks, rc/qa fast-forward, version)
    step {
      name       = "gcr.io/google.com/cloudsdktool/cloud-sdk"
      entrypoint = "bash"
      env = [
        "GIT_REF=$_GIT_REF",
        "_MODE=${each.value.manual_mode}",
        "_GITHUB_OWNER=${var.github_owner}",
        "_GITHUB_REPO=${var.github_repo}",
        "_IMAGE_SOURCE=${each.value.image_source != null ? local.registry_path[each.value.image_source] : ""}",
        "_PROJECT=${each.value.project_id}",
      ]
      secret_env = ["GITHUB_TOKEN"]
      args       = ["-c", "${local.clone_script}\nbash /workspace/scripts/cb-prepare.sh"]
    }

    step {
      name       = "gcr.io/cloud-builders/docker"
      entrypoint = "bash"
      dir        = "/workspace/repo"
      env = [
        "_ENV=${each.key}",
        "_SERVICE=${local.app[each.key].service}",
        "_PROJECT=${each.value.project_id}",
        "_REGION=${var.region}",
        "_REPO=${google_artifact_registry_repository.app[each.key].repository_id}",
        "_REGISTRY_HOST=${var.region}-docker.pkg.dev/${each.value.project_id}",
      ]
      args = ["/workspace/scripts/cb-build.sh"]
    }

    step {
      name       = "gcr.io/google.com/cloudsdktool/cloud-sdk"
      entrypoint = "bash"
      dir        = "/workspace/repo"
      env = [
        "_ENV=${each.key}",
        "_SERVICE=${local.app[each.key].service}",
        "_PROJECT=${each.value.project_id}",
        "_REGION=${var.region}",
        "_RUNTIME_SA=${local.app[each.key].runtime_sa}",
        "_MODE=${each.value.manual_mode}",
      ]
      args = ["/workspace/scripts/cb-deploy.sh"]
    }

    # release mode: fast-forward main to the deployed tag
    step {
      name       = "gcr.io/google.com/cloudsdktool/cloud-sdk"
      entrypoint = "bash"
      dir        = "/workspace/repo"
      env        = ["_MODE=${each.value.manual_mode}", "GIT_REF=$_GIT_REF"]
      args       = ["/workspace/scripts/cb-finalize.sh"]
    }

    step {
      name       = "gcr.io/google.com/cloudsdktool/cloud-sdk"
      entrypoint = "bash"
      dir        = "/workspace/repo"
      env = [
        "_ENV=${each.key}",
        "_SERVICE=${local.app[each.key].service}",
        "_PROJECT=${each.value.project_id}",
        "_REGION=${var.region}",
        "_GITHUB_OWNER=${var.github_owner}",
        "_GITHUB_REPO=${var.github_repo}",
        "_BUILD_ID=$_BUILD_ID",
        "_BUILD_PROJECT=${var.devops_project_id}",
      ]
      secret_env = ["GITHUB_TOKEN"]
      args       = ["/workspace/scripts/cb-status.sh"]
    }

    available_secrets {
      secret_manager {
        env          = "GITHUB_TOKEN"
        version_name = "projects/${var.devops_project_id}/secrets/github-token/versions/latest"
      }
    }
  }

  # only the ref is chosen at run time; everything else is fixed in the steps
  substitutions = {
    _GIT_REF  = "rc/dv"
    _BUILD_ID = "$${BUILD_ID}"
  }

  depends_on = [google_project_service.devops_apis, google_secret_manager_secret_iam_member.github_token]
}

# ------------------------------------------------------------------
# Release: manual trigger (GCP-DEPLOY action=release) that tags the commit
# currently on rc/qa as X.Y.Z, once it has a successful deploy/qa status, and
# tags the QA image of that commit X.Y.Z (what pd deploys). No deploy rights.
# ------------------------------------------------------------------
resource "google_service_account" "release" {
  project      = var.devops_project_id
  account_id   = "cb-${var.app_name}-release"
  display_name = "${var.app_name} release tagging"
}

resource "google_storage_bucket_iam_member" "cb_logs_release" {
  bucket = google_storage_bucket.cb_logs.name
  role   = "roles/storage.admin"
  member = "serviceAccount:${google_service_account.release.email}"
}

resource "google_project_iam_member" "release_logwriter" {
  project = var.devops_project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.release.email}"
}

resource "google_cloudbuild_trigger" "release" {
  project         = var.devops_project_id
  name            = "release-tag-${var.app_name}"
  description     = "GCP-DEPLOY release: tag the QA-tested rc/qa commit X.Y.Z"
  location        = var.region
  service_account = google_service_account.release.id

  source_to_build {
    uri       = "https://github.com/${var.github_owner}/${var.github_repo}"
    ref       = "refs/heads/main"
    repo_type = "GITHUB"
  }

  build {
    logs_bucket = google_storage_bucket.cb_logs.url

    step {
      name       = "gcr.io/google.com/cloudsdktool/cloud-sdk"
      entrypoint = "bash"
      env = [
        "GIT_REF=rc/qa",
        "VERSION_OVERRIDE=$_VERSION",
        "_GITHUB_OWNER=${var.github_owner}",
        "_GITHUB_REPO=${var.github_repo}",
        "_TAGGER_EMAIL=${google_service_account.release.email}",
        "_QA_IMAGES=${local.registry_path[local.promote_env]}",
        "_QA_PROJECT=${var.envs[local.promote_env].project_id}",
      ]
      secret_env = ["GITHUB_TOKEN"]
      args       = ["-c", "${local.clone_script}\nbash /workspace/scripts/cb-release.sh"]
    }

    available_secrets {
      secret_manager {
        env          = "GITHUB_TOKEN"
        version_name = "projects/${var.devops_project_id}/secrets/github-token/versions/latest"
      }
    }
  }

  substitutions = {
    _VERSION = ""
  }

  depends_on = [google_project_service.devops_apis, google_secret_manager_secret_iam_member.github_token]
}

# ------------------------------------------------------------------
# CI: PR checks + push tests (cloudbuild-ci.yaml), reported to GitHub as check
# runs by the Cloud Build GitHub App. No deploy permissions.
# ------------------------------------------------------------------
resource "google_service_account" "ci" {
  project      = var.devops_project_id
  account_id   = "cb-${var.app_name}-ci"
  display_name = "${var.app_name} CI checks"
}

resource "google_storage_bucket_iam_member" "cb_logs_ci" {
  bucket = google_storage_bucket.cb_logs.name
  role   = "roles/storage.admin"
  member = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_project_iam_member" "ci_logwriter" {
  project = var.devops_project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_secret_manager_secret_iam_member" "github_token_ci" {
  project   = var.devops_project_id
  secret_id = "github-token"
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.ci.email}"
}

locals {
  ci_substitutions = {
    _LOGS_BUCKET    = google_storage_bucket.cb_logs.url
    _DEVOPS_PROJECT = var.devops_project_id
    _GITHUB_OWNER   = var.github_owner
    _GITHUB_REPO    = var.github_repo
  }
}

resource "google_cloudbuild_trigger" "ci_pr" {
  project         = var.devops_project_id
  name            = "ci-pr-${var.app_name}"
  description     = "PR checks: branch policy, PR title, pytest, terraform fmt/validate"
  location        = var.region
  service_account = google_service_account.ci.id

  github {
    owner = var.github_owner
    name  = var.github_repo

    pull_request {
      branch = ".*"
    }
  }

  filename           = "cloudbuild-ci.yaml"
  include_build_logs = "INCLUDE_BUILD_LOGS_WITH_STATUS"
  substitutions      = local.ci_substitutions
  tags               = ["ci"]

  depends_on = [google_project_service.devops_apis, google_secret_manager_secret_iam_member.github_token_ci]
}

resource "google_cloudbuild_trigger" "ci_push" {
  project         = var.devops_project_id
  name            = "ci-push-${var.app_name}"
  description     = "Push checks on rc/dv, rc/qa and main: pytest, terraform fmt/validate"
  location        = var.region
  service_account = google_service_account.ci.id

  github {
    owner = var.github_owner
    name  = var.github_repo

    push {
      branch = "^(rc/dv|rc/qa|main)$"
    }
  }

  filename           = "cloudbuild-ci.yaml"
  include_build_logs = "INCLUDE_BUILD_LOGS_WITH_STATUS"
  substitutions      = local.ci_substitutions
  tags               = ["ci"]

  depends_on = [google_project_service.devops_apis, google_secret_manager_secret_iam_member.github_token_ci]
}

# ------------------------------------------------------------------
# GCP-DEPLOY: GitHub Actions authenticates with Workload Identity Federation
# (OIDC, no keys) as a dispatcher SA that can only start the manual triggers
# and read their builds and logs.
# ------------------------------------------------------------------
resource "google_project_service" "wif_apis" {
  for_each = toset(["sts.googleapis.com", "iamcredentials.googleapis.com"])

  project            = var.devops_project_id
  service            = each.value
  disable_on_destroy = false
}

resource "google_iam_workload_identity_pool" "github" {
  project                   = var.devops_project_id
  workload_identity_pool_id = "github"
  display_name              = "GitHub Actions"

  depends_on = [google_project_service.wif_apis]
}

resource "google_iam_workload_identity_pool_provider" "github" {
  project                            = var.devops_project_id
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-actions"
  display_name                       = "GitHub Actions OIDC"

  attribute_mapping = {
    "google.subject"       = "assertion.sub"
    "attribute.repository" = "assertion.repository"
    "attribute.workflow"   = "assertion.workflow_ref"
  }

  # only GCP-DEPLOY as defined on main (source of truth), run from main
  attribute_condition = "assertion.repository == '${var.github_owner}/${var.github_repo}' && assertion.workflow_ref == '${var.github_owner}/${var.github_repo}/.github/workflows/gcp-deploy.yml@refs/heads/main' && assertion.ref == 'refs/heads/main'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

resource "google_service_account" "dispatch" {
  project      = var.devops_project_id
  account_id   = "gh-${var.app_name}-dispatch"
  display_name = "GCP-DEPLOY dispatcher (GitHub Actions via WIF)"
}

resource "google_service_account_iam_member" "dispatch_wif" {
  service_account_id = google_service_account.dispatch.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${var.github_owner}/${var.github_repo}"
}

# run triggers, read builds
resource "google_project_iam_member" "dispatch_builds" {
  for_each = toset(["roles/cloudbuild.builds.editor", "roles/serviceusage.serviceUsageConsumer"])

  project = var.devops_project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.dispatch.email}"
}

# running a trigger acts as its build SA
resource "google_service_account_iam_member" "dispatch_actas" {
  for_each = merge(
    { for env, sa in google_service_account.build : env => sa.name },
    { release = google_service_account.release.name },
  )

  service_account_id = each.value
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.dispatch.email}"
}

# read the build logs (custom logs bucket) for the job log and summary
resource "google_storage_bucket_iam_member" "dispatch_logs" {
  bucket = google_storage_bucket.cb_logs.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.dispatch.email}"
}
