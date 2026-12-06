# The `settings` environment in github-infra, restricted to main with admin
# bypass disabled. Holds ADMIN_TOKEN so only the Settings workflow's apply on
# main and daily drift plan receive it, never pull requests.

resource "github_repository_environment" "settings" {
  repository        = github_repository.this["github-infra"].name
  environment       = "settings"
  can_admins_bypass = false

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

resource "github_repository_environment_deployment_policy" "settings_main" {
  repository     = github_repository.this["github-infra"].name
  environment    = github_repository_environment.settings.environment
  branch_pattern = "main"
}
