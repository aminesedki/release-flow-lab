output "registry_urls" {
  description = "Artifact Registry repository URL per environment"
  value = {
    for env, repo in google_artifact_registry_repository.app :
    env => "${var.region}-docker.pkg.dev/${repo.project}/${repo.repository_id}"
  }
}

output "log_bucket" {
  description = "Cloud Build log bucket URL (devops project)"
  value       = google_storage_bucket.cb_logs.url
}

output "branch_triggers" {
  description = "Branch deploy trigger name per environment"
  value       = { for env, t in google_cloudbuild_trigger.branch : env => t.name }
}

output "tag_triggers" {
  description = "Tag release trigger name per environment (only where watch_tags is true)"
  value       = { for env, t in google_cloudbuild_trigger.tags : env => t.name }
}

output "build_sas" {
  description = "Build service account email per environment (in the devops project)"
  value       = { for env, sa in google_service_account.build : env => sa.email }
}

output "manual_deploy_webhooks" {
  description = "Manual deploy webhook URL per environment (call with X-GCP-Webhook-Secret header)"
  value = {
    for env, t in google_cloudbuild_trigger.manual :
    env => "https://cloudbuild.googleapis.com/v1/projects/${var.devops_project_id}/locations/${var.region}/triggers/${t.name}:webhook"
  }
}

output "manual_deploy_webhook_keys" {
  description = "Webhook secret values (store as GitHub secrets, never commit)"
  value       = { for env, v in google_secret_manager_secret_version.webhook_key : env => v.secret_data }
  sensitive   = true
}

output "release_webhook" {
  description = "Release (tagging) webhook URL"
  value       = "https://cloudbuild.googleapis.com/v1/projects/${var.devops_project_id}/locations/${var.region}/triggers/${google_cloudbuild_trigger.release.name}:webhook"
}

output "release_webhook_key" {
  description = "Release webhook secret value (store as GitHub secret WEBHOOK_KEY_RELEASE)"
  value       = google_secret_manager_secret_version.webhook_key_release.secret_data
  sensitive   = true
}
