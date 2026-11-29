# github-infra

Shared configuration for the benbirt GitHub account: the repository list,
managed repository settings and reusable GitHub Actions workflows.

## Repositories

[`repos.jsonnet`](repos.jsonnet) lists every known unarchived repository in the
account. Entries under `managed` follow a shared scheme and record what varies
between repositories. Entries under `unmanaged` are left alone and state why.

Run `bazel build //:repos` to compile the list to `bazel-bin/repos.json`. Run
`bazel test //...` to check the compiled list against
[`schema/repos.schema.json`](schema/repos.schema.json), which documents the
fields and their defaults.

When adding a repository under `managed`, include it in both `ADMIN_TOKEN` and
`AUTOMATION_TOKEN`. [`token-access.yaml`](.github/workflows/token-access.yaml)
checks that each token can reach every managed repository on pull requests and
pushes to `main` that change `repos.jsonnet`, daily at 06:11 UTC and on manual
runs, though it verifies repository access only and not permission levels.

## Repository settings

The OpenTofu module in [`github/`](github/) manages repository settings,
default-branch rulesets and GitHub Pages for every repository under `managed` in
`repos.jsonnet`. See [`github/repos.tf`](github/repos.tf) for what is set.

Settings change through pull requests editing `repos.jsonnet` or `github/`.
[`settings.yaml`](.github/workflows/settings.yaml) calls
[`tofu.yml`](#opentofu) for `//github:github`, planning on pull requests and
applying on pushes and manual runs on `main`. It sets `plan_dependabot: false`
so `ADMIN_TOKEN` never reaches Dependabot pull requests.

The Settings workflow uses two repository secrets:

- `ADMIN_TOKEN`: a fine-grained personal access token with read and write access
  to **Administration**, **Contents** and **Pages** on the managed repositories,
  held only by this repository.
- `CLOUDFLARE_API_TOKEN`: a Cloudflare API token with read and write access to
  the `github-infra-tofu-state` R2 state bucket only.

### Drift

The Settings workflow's schedule runs a drift plan of `//github:github` daily at
06:43 UTC without applying; see [OpenTofu](#opentofu) for how drift issues are
opened and closed. Put a change in `github/` or `repos.jsonnet` to keep it, or
run the Settings workflow manually on `main` to revert it.

## OpenTofu

[`tofu.yml`](.github/workflows/tofu.yml) is a reusable workflow for rules_tofu
`tf_deploy` targets. What it runs depends on the calling workflow's event:

- `pull_request`: runs `<target>.plan` with `-lock=false`. Pull requests from
  forks are skipped because they receive no secrets; Dependabot pull requests
  are skipped when `plan_dependabot` is `false`.
- `push` or `workflow_dispatch` on `main`: runs `<target>.apply` with
  `-auto-approve` and `-lock-timeout=15m`.
- `schedule`: runs `<target>.plan` with `-lock=false -detailed-exitcode`. On
  differences, it comments on the open `drift` issue titled
  `Drift: <target> differs from its configuration`, opening one if needed, and
  fails the run so GitHub sends a failure notification. Once a scheduled run
  finds no differences, it closes that issue.

Concurrency is scoped per `target`: each pull request gets its own plan group
where a newer push cancels an earlier run; drift runs share a group; applies
share a group so they serialise and are never cancelled.

The calling workflow chooses the triggering paths, sets the schedule and grants
`issues: write`:

```yaml
permissions:
  contents: read
  issues: write

jobs:
  infra:
    uses: benbirt/github-infra/.github/workflows/tofu.yml@<commit sha> # <tag>
    with:
      target: //infra:infra
      r2_access_key_id: <token id>
    secrets:
      CLOUDFLARE_API_TOKEN: ${{ secrets.CLOUDFLARE_API_TOKEN }}
```

| Input              | Default  | Meaning                                                                                                                   |
| ------------------ | -------- | ------------------------------------------------------------------------------------------------------------------------- |
| `target`           | required | The `tf_deploy` target to plan and apply, such as `//infra:infra`.                                                        |
| `r2_access_key_id` | required | ID of the token in `CLOUDFLARE_API_TOKEN`, exported as `AWS_ACCESS_KEY_ID`. Not a secret.                                 |
| `check`            | none     | A target to `bazel run` before planning or applying.                                                                      |
| `plan_dependabot`  | `true`   | Whether to plan Dependabot pull requests. Planning them requires the same secrets in the repository's Dependabot secrets. |

Secrets:

- `CLOUDFLARE_API_TOKEN` (required): Cloudflare API token for the R2 state
  bucket. Exported as `CLOUDFLARE_API_TOKEN`. Its SHA-256 is masked in the log
  and exported as `AWS_SECRET_ACCESS_KEY`.
- `ADMIN_TOKEN` (optional): GitHub token passed to the `github` provider as
  `GITHUB_TOKEN`.
- `POSTHOG_API_KEY` (optional): API key read by the `posthog` provider.

### R2 state credentials

[R2's S3 API](https://developers.cloudflare.com/r2/api/tokens/) takes an API
token's ID as the access key ID and the token's SHA-256 as the secret access
key. A token's ID is fixed for its life. Replacing the token produces a new ID,
so every caller's `r2_access_key_id` must change with the secret. The ID is a
workflow input rather than in `backend "s3"` because the S3 backend refuses to
mix a configured `access_key` with a secret from the environment, and OpenTofu
refuses sensitive values in a backend block.

For an account-owned token, read its ID from Cloudflare's verify endpoint:

```sh
curl -s -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
  https://api.cloudflare.com/client/v4/accounts/<account id>/tokens/verify \
  | jq -r .result.id
```

To plan locally, export the same two variables:

```sh
export AWS_ACCESS_KEY_ID=<token id>
export AWS_SECRET_ACCESS_KEY=$(printf '%s' "$CLOUDFLARE_API_TOKEN" | sha256sum | cut -d ' ' -f 1)
```

## Bazel updates

[`scheduled-bazel-updates.yaml`](.github/workflows/scheduled-bazel-updates.yaml)
runs [`bazel-updates.yml`](.github/workflows/bazel-updates.yml) daily and on
manual runs for every managed repository in `repos.jsonnet` with
`build: bazel`, passing that repository's `bazel_updates` and `auto_merge`
fields. Adding a Bazel repository to `repos.jsonnet` is enough; it needs no
workflow of its own.

`bazel-updates.yml` makes the updates that Dependabot cannot. Dependabot's
`bazel` updater evaluates `MODULE.bazel` without the files that module
extensions read (rules_js reads `package.json`, gazelle's `go_deps` reads
`go.mod`), so it fails wherever those are used.

Each kind of update gets its own branch, `bazel-updates/<kind>`, and pull
request:

- `bazel-version`: the latest Bazel release, written to every file in
  `bazelversion_files`.
- `modules`: each `bazel_dep` in the root `MODULE.bazel` to the newest version
  in the Bazel Central Registry that is not yanked and not a pre-release.
- `node-version`: the newest Node in the major version already in use that
  the pinned rules_nodejs can fetch. It does nothing without rules_nodejs.
- `commits`: each `git_override` with a `commit` and a `remote`, moved to the
  head of the remote's `main` branch, on its own branch
  `bazel-updates/<module>`. Every module followed by commit is assumed to
  follow `main`; a remote without one fails the job. It does nothing without
  such a `git_override`.

Versions only move forwards. `MODULE.bazel.lock` is refreshed with
`bazel mod deps --lockfile_mode=update`. A branch that already holds the same
update on top of the default branch is left alone, so a pull request waiting
on CI is not restarted every day.

Only the root `MODULE.bazel` is edited. Modules nested in the repository (such
as integration-test workspaces) keep their own `bazel_dep` versions.

### Inputs

| Input                | Default                                      | Meaning                                                                                                                                                                     |
| -------------------- | -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `repository`         | calling repository                           | The repository to update, as `owner/name`.                                                                                                                                  |
| `updates`            | `bazel-version modules node-version commits` | Which of `bazel-version`, `modules`, `node-version` and `commits` to make, separated by spaces.                                                                             |
| `skip_modules`       | none                                         | Modules never to update, separated by spaces: neither their `bazel_dep` version nor their `git_override` commit. Modules named in an override never get a registry version. |
| `bazelversion_files` | `.bazelversion`                              | The `.bazelversion` files to keep identical, separated by spaces. Glob patterns are expanded.                                                                               |
| `auto_merge`         | `true`                                       | Whether to turn on auto-merge (squash) once the pull request is opened.                                                                                                     |

### Token

The workflow needs an `AUTOMATION_TOKEN` secret: a fine-grained personal
access token with read and write access to **Contents** and **Pull requests**
in each repository it updates. `GITHUB_TOKEN` will not do, because its pushes
and merges trigger no workflows, so CI would not run on the pull request. The
token is given only to the step that pushes and opens the pull request. The
steps that run Bazel and module extensions never see it.

Auto-merge also needs **Allow auto-merge** turned on in the repository's
settings.

### Calling directly

Another repository can still call
`benbirt/github-infra/.github/workflows/bazel-updates.yml` directly. Pin it by
commit SHA with the release tag as a comment (`@<commit sha> # v1.1.0`) so
Dependabot's `github-actions` updater updates both on new releases. Releases
are tagged with full semantic versions so Dependabot can compare them.

## Dependabot auto-merge

[`dependabot-auto-merge.yaml`](.github/workflows/dependabot-auto-merge.yaml)
runs hourly and on manual runs for every managed repository in `repos.jsonnet`
whose `auto_merge` field is not `false`. It turns on auto-merge (squash) for
each open, non-draft Dependabot pull request that does not have it yet; the
merge then waits for the repository's required checks. If turning on auto-merge
fails on one pull request, the error is reported, the rest still run and the
job fails at the end.

Managed repositories need no auto-merge workflow of their own and no
`AUTOMATION_TOKEN` in their Dependabot secrets. Set `auto_merge: false` in
`repos.jsonnet` to keep a repository's Dependabot and Bazel update pull
requests manual.

The workflow uses the `AUTOMATION_TOKEN` secret, which needs read and write
access to **Pull requests** and **Contents** on each repository. Merges made
with `GITHUB_TOKEN` trigger no workflows; `AUTOMATION_TOKEN` merges do, so the
merge is deployed.
