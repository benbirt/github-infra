# Settings as they exist on GitHub today where they differ from the defaults in
# repos.tf, so the initial import changes nothing. Delete this file in the
# pull request that gives them the defaults.

locals {
  as_found = {
    cv = {
      allow_auto_merge       = false
      allow_merge_commit     = true
      delete_branch_on_merge = false
      ruleset                = false
      dependabot_alerts      = false
    }
  }
}
