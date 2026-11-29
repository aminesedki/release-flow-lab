variable "devops_project_id" {
  description = "Dedicated devops project hosting the state, triggers, build SAs and logs"
  type        = string
  default     = "aminesedki-rf2-devops"
}

variable "region" {
  description = "Region for all resources"
  type        = string
  default     = "europe-west9"
}

variable "app_name" {
  description = "Application name used as resource prefix"
  type        = string
  default     = "release-flow-lab"
}

variable "github_owner" {
  description = "GitHub owner of the repository watched by the Cloud Build triggers"
  type        = string
  default     = "aminesedki"
}

variable "github_repo" {
  description = "GitHub repository name watched by the Cloud Build triggers"
  type        = string
  default     = "release-flow-lab"
}

variable "alert_email" {
  description = "Email address receiving the environment uptime alerts"
  type        = string
  default     = "aminesedki.dev@gmail.com"
}

variable "envs" {
  description = "Environments: one GCP project each, with the git branch that deploys to it"
  type = map(object({
    project_id   = string
    branch       = string
    watch_tags   = optional(bool, false)
    watch_branch = optional(bool, true)
    tag_pattern  = optional(string)
    # manual (GCP-DEPLOY) webhook build behavior:
    #   any     - deploy the requested branch/tag as is (dv)
    #   promote - fast-forward rc/qa to rc/dv, then deploy rc/qa (qa)
    #   release - deploy a QA-tested stable tag, then fast-forward main (pd)
    manual_mode = optional(string, "any")
    approval    = optional(bool, false) # manual build waits for approval
    # build once: deploy the image another env tested (by digest) instead of
    # rebuilding, e.g. pd = "qa" (the release step tags the QA image X.Y.Z)
    image_source = optional(string)
  }))

  validation {
    condition     = alltrue([for e in var.envs : contains(["any", "promote", "release"], e.manual_mode)])
    error_message = "manual_mode must be any, promote or release."
  }
}
