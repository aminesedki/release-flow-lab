devops_project_id = "aminesedki-rf2-devops"

envs = {
  # dv: every branch/tag push auto-deploys; GCP-DEPLOY deploy-dv deploys any ref
  dv = {
    project_id   = "aminesedki-rf2-dv"
    branch       = ".*"
    watch_tags   = true
    watch_branch = true
    tag_pattern  = ".*"
    manual_mode  = "any"
  }
  # qa: manual only (GCP-DEPLOY deploy-qa fast-forwards rc/qa to rc/dv)
  qa = {
    project_id   = "aminesedki-rf2-qa"
    branch       = "rc/qa"
    watch_tags   = false
    watch_branch = false
    manual_mode  = "promote"
  }
}

# pd: re-add here once its billing link is restored (project aminesedki-rf2-pd):
#   pd = { project_id = "aminesedki-rf2-pd", branch = "main",
#          watch_tags = false, watch_branch = false,
#          manual_mode = "release", approval = true, image_source = "qa" }
