# The Cloudflare R2 bucket that holds each repository's OpenTofu state: one
# for every repository with `tofu` targets in repos.jsonnet, named
# <repository>-tofu-state with dots as hyphens.
#
# This creates only the bucket. The repository still needs its own account API
# token with Object Read & Write on that bucket alone, made by hand.
locals {
  cloudflare_account_id = "5154cc96c06ec81c712d8fd51a642c9c"

  state_buckets = {
    for name, repo in local.repos :
    name => "${replace(name, ".", "-")}-tofu-state" if length(try(repo.tofu, [])) > 0
  }

  # Buckets that existed before this file. Each is imported once its
  # repository has `tofu` targets; delete a name once its bucket is in state.
  state_buckets_to_import = setintersection(keys(local.state_buckets), [
    "benbirt.io",
    "eavesbard",
    "flip7-scorecard",
    "github-infra",
    "skyjo",
    "tlog-viewer",
  ])
}

# Authenticates from CLOUDFLARE_API_TOKEN, the token that also reaches this
# configuration's state.
provider "cloudflare" {}

resource "cloudflare_r2_bucket" "state" {
  for_each = local.state_buckets

  account_id   = local.cloudflare_account_id
  name         = each.value
  jurisdiction = "eu"

  lifecycle {
    # Losing a bucket loses the state in it.
    prevent_destroy = true
    # Cloudflare only honours location when a bucket is first created, and the
    # imported buckets already have one set by hand.
    ignore_changes = [location]
  }
}

import {
  for_each = local.state_buckets_to_import

  to = cloudflare_r2_bucket.state[each.key]
  id = "${local.cloudflare_account_id}/${local.state_buckets[each.key]}/eu"
}
