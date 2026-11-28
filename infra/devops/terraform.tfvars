devops_project_id = "aminesedki-rf2-devops"

envs = {
  dv = {
    project_id   = "aminesedki-rf2-dv"
    branch       = ".*"
    watch_tags   = true
    watch_branch = true
    tag_pattern  = ".*"
  }
  qa = {
    project_id   = "aminesedki-rf2-qa"
    branch       = "rc/qa"
    watch_tags   = true
    watch_branch = false
    tag_pattern  = "^[0-9]+\\.[0-9]+\\.[0-9]+-rc\\.[0-9]+$"
  }
}

# pd: re-add here once its billing link is restored (project aminesedki-rf2-pd):
#   pd = { project_id = "aminesedki-rf2-pd", branch = "main",
#          watch_tags = true, watch_branch = false,
#          tag_pattern = "^[0-9]+\\.[0-9]+\\.[0-9]+$" }
