# Repository settings, default-branch rulesets and GitHub Pages for every
# repository under `managed` in repos.jsonnet (compiled by //:repos to
# ../repos.json).

locals {
  repos = jsondecode(file("${path.module}/../repos.json")).managed

  # GitHub Actions' app ID. Requiring it on each check means a status with the
  # same name from anywhere else does not count.
  github_actions_app_id = 15368
}

# Shared repository settings plus per-repository description, visibility
# and homepage. The homepage is https://<pages.domain> when Pages is set and
# empty otherwise.
resource "github_repository" "this" {
  for_each = local.repos

  name         = each.key
  description  = try(each.value.description, null)
  homepage_url = try("https://${each.value.pages.domain}", null)
  visibility   = try(each.value.visibility, "public")

  # A new repository starts with a commit on its default branch. Without one
  # nothing can reach that branch: the ruleset below requires a pull request,
  # and a pull request needs a branch to target.
  auto_init = true

  has_issues      = true
  has_projects    = false
  has_wiki        = false
  has_discussions = false

  allow_merge_commit          = false
  allow_squash_merge          = true
  allow_rebase_merge          = true
  allow_auto_merge            = true
  allow_update_branch         = false
  delete_branch_on_merge      = true
  web_commit_signoff_required = false
  squash_merge_commit_title   = "COMMIT_OR_PR_TITLE"
  squash_merge_commit_message = "COMMIT_MESSAGES"

  # Secret scanning needs GitHub Advanced Security on a private repository.
  dynamic "security_and_analysis" {
    for_each = try(each.value.visibility, "public") == "public" ? [1] : []
    content {
      secret_scanning {
        status = "enabled"
      }
      secret_scanning_push_protection {
        status = "enabled"
      }
    }
  }

  # Removing a repository from `managed` archives it on GitHub rather than
  # deleting it.
  archive_on_destroy = true

  # auto_init only means anything when the repository is created.
  lifecycle {
    ignore_changes = [auto_init]
  }
}

# Protects the default branch against deletion and force pushes. Pull requests
# are required unless direct_pushes is set; required_checks, when non-empty,
# must come from GitHub Actions.
resource "github_repository_ruleset" "default_branch" {
  for_each = local.repos

  name        = "main"
  repository  = github_repository.this[each.key].name
  target      = "branch"
  enforcement = "active"

  conditions {
    ref_name {
      include = ["~DEFAULT_BRANCH"]
      exclude = []
    }
  }

  rules {
    deletion         = true
    non_fast_forward = true

    dynamic "pull_request" {
      for_each = try(each.value.direct_pushes, false) ? [] : [1]
      content {
        allowed_merge_methods             = ["squash", "rebase"]
        required_approving_review_count   = 0
        dismiss_stale_reviews_on_push     = false
        require_code_owner_review         = false
        require_last_push_approval        = false
        required_review_thread_resolution = false
      }
    }

    dynamic "required_status_checks" {
      for_each = length(each.value.required_checks) > 0 ? [1] : []
      content {
        strict_required_status_checks_policy = false
        do_not_enforce_on_create             = false

        dynamic "required_check" {
          for_each = each.value.required_checks
          content {
            context        = required_check.value
            integration_id = local.github_actions_app_id
          }
        }
      }
    }
  }
}

# Workflow-built GitHub Pages with custom domain and enforced HTTPS for
# repositories that set `pages`.
#
# Creating a site takes three applies with provider 6.13.0, which never sends
# the domain when it creates one: it sends https_enforced alone, and GitHub
# refuses that with "The certificate does not exist yet". List the new
# repository in pages_awaiting_certificate and apply, which creates the site
# without a domain. Apply again (re-run the workflow), which sets the domain.
# Once GitHub has issued the certificate, take the repository off the list.
locals {
  pages_awaiting_certificate = []
}

resource "github_repository_pages" "this" {
  for_each = {
    for name, repo in local.repos : name => repo
    if can(repo.pages) && !contains(local.pages_awaiting_import, name)
  }

  repository = github_repository.this[each.key].name
  build_type = "workflow"
  cname      = each.value.pages.domain
  # Unset rather than false: the provider would send false just the same.
  https_enforced = contains(local.pages_awaiting_certificate, each.key) ? null : true

  lifecycle {
    # A site that leaves this configuration is forgotten, not deleted: deleting
    # it takes the site offline and discards its certificate. Renaming a
    # repository would otherwise do that, because the provider replaces the
    # site when its repository's name changes.
    destroy = false
  }
}

# Turns on Dependabot alerts: GitHub warns when a dependency has a known
# vulnerability.
resource "github_repository_vulnerability_alerts" "this" {
  for_each = local.repos

  repository = github_repository.this[each.key].name
  enabled    = true
}

# Opens Dependabot pull requests that update vulnerable dependencies to fixed
# versions. Needs alerts on, so repository comes from the alert resource.
resource "github_repository_dependabot_security_updates" "this" {
  for_each = local.repos

  repository = github_repository_vulnerability_alerts.this[each.key].repository
  enabled    = true
}

# skyjo was renamed to skyjo-scorecard. The provider renames a repository in
# place, and these keep its other settings under the new name. Delete this
# once it has been applied.
moved {
  from = github_repository.this["skyjo"]
  to   = github_repository.this["skyjo-scorecard"]
}

moved {
  from = github_repository_ruleset.default_branch["skyjo"]
  to   = github_repository_ruleset.default_branch["skyjo-scorecard"]
}

moved {
  from = github_repository_vulnerability_alerts.this["skyjo"]
  to   = github_repository_vulnerability_alerts.this["skyjo-scorecard"]
}

moved {
  from = github_repository_dependabot_security_updates.this["skyjo"]
  to   = github_repository_dependabot_security_updates.this["skyjo-scorecard"]
}

moved {
  from = cloudflare_r2_bucket.state["skyjo"]
  to   = cloudflare_r2_bucket.state["skyjo-scorecard"]
}

# The Pages site cannot move with them: the provider would replace it. It is
# left out here, so that this apply forgets it under the old name, and is
# imported under the new name by the next change.
locals {
  pages_awaiting_import = ["skyjo-scorecard"]
}
