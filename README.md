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

## Repository settings

The OpenTofu module in [`github/`](github/) manages repository settings,
default-branch rulesets and GitHub Pages for every repository under `managed` in
`repos.jsonnet`; see [`github/repos.tf`](github/repos.tf). It also manages a
Cloudflare R2 state bucket in the EU jurisdiction for every managed repository
with `tofu` targets in `repos.jsonnet`; see
[`github/state.tf`](github/state.tf). Each bucket is named
`<repository>-tofu-state` with dots replaced by hyphens, such as
`benbirt-io-tofu-state` for `benbirt.io`, and has `prevent_destroy`. Only the
bucket is created; see [R2 state credentials](#r2-state-credentials) for the
repository's API token.

Settings change through pull requests editing `repos.jsonnet` or `github/`.
[`settings.yml`](.github/workflows/settings.yml) calls
[`tofu.yml`](#opentofu) for `//github:github`, planning on pull requests
(including Dependabot's) and applying on pushes and manual runs on `main`. It
sets `refresh_pull_requests: false` and `apply_environment: settings`.

Pull request plans skip refresh rather than using a read-only GitHub token
because GitHub only returns a repository's merge settings to tokens that can
push (`github` provider issue #3382); a read-only token plans false changes.
Changes made in GitHub or Cloudflare are found by the daily drift plan, which
refreshes and runs in the `settings` environment.

The Settings workflow uses two secrets:

- `ADMIN_TOKEN`: a fine-grained personal access token with read and write access
  to **Administration**, **Contents** and **Pages** on the managed repositories.
  Stored only in this repository's `settings` environment (deployable only from
  `main`), not as a repository secret, so pull requests never hold a GitHub
  token that can change settings.
- `CLOUDFLARE_API_TOKEN`: the `github-infra-tofu` Cloudflare API token, used
  both for this configuration's state and by the `cloudflare` provider. It needs
  **Workers R2 Storage: Edit** at account scope to manage buckets, which also
  lets it read and write every repository's state bucket. Stored as a repository
  secret and as a Dependabot secret so pull requests, including Dependabot's,
  can plan. Pull request plans therefore hold this token, and need its R2
  permission when importing a bucket because an `import` block reads from
  Cloudflare even with `-refresh=false`.

### Drift

The Settings workflow's schedule runs a drift plan of `//github:github` daily at
06:43 UTC without applying; see [OpenTofu](#opentofu) for how drift issues are
opened and closed. Put a change in `github/` or `repos.jsonnet` to keep it, or
run the Settings workflow manually on `main` to revert it.

## OpenTofu

[`tofu.yml`](.github/workflows/tofu.yml) is a reusable workflow for rules_tofu
`tf_deploy` targets. What it runs depends on the calling workflow's event:

- `pull_request`: runs `<target>.plan` with `-lock=false`, and `-refresh=false`
  when `refresh_pull_requests` is `false`. Pull requests from forks are skipped
  because they receive no secrets; Dependabot pull requests are skipped when
  `plan_dependabot` is `false`.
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

| Input                   | Default  | Meaning                                                                                                                                                                                                                                            |
| ----------------------- | -------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `target`                | required | The `tf_deploy` target to plan and apply, such as `//infra:infra`.                                                                                                                                                                                 |
| `r2_access_key_id`      | required | ID of the token in `CLOUDFLARE_API_TOKEN`, exported as `AWS_ACCESS_KEY_ID`. Not a secret.                                                                                                                                                          |
| `check`                 | none     | A target to `bazel run` before planning or applying.                                                                                                                                                                                               |
| `plan_dependabot`       | `true`   | Whether to plan Dependabot pull requests. Planning them requires the secrets pull requests use in the repository's Dependabot secrets.                                                                                                             |
| `refresh_pull_requests` | `true`   | Whether pull request plans refresh from the providers. When `false`, plans run with `-refresh=false`, comparing configuration with state and needing no provider credentials unless importing resources.                                           |
| `apply_environment`     | none     | GitHub environment for every event except `pull_request` (applies on `main`, manual runs and scheduled drift plans), so its secrets never reach pull requests. With an environment limited to `main`, a manual run from another branch is refused. |

Secrets:

- `CLOUDFLARE_API_TOKEN` (required): Cloudflare API token for the R2 state
  bucket. Exported as `CLOUDFLARE_API_TOKEN`. Its SHA-256 is masked in the log
  and exported as `AWS_SECRET_ACCESS_KEY`.
- `ADMIN_TOKEN` (optional): GitHub token passed to the `github` provider as
  `GITHUB_TOKEN`.
- `POSTHOG_API_KEY` (optional): API key read by the `posthog` provider.

### R2 state credentials

[`github/state.tf`](github/state.tf) manages each repository's state bucket, but
its Cloudflare account API token is made by hand with **Object Read & Write** on
that bucket alone. For `github-infra`'s own token, see
[Repository settings](#repository-settings).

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

## Bazel CI

[`bazel-ci`](.github/actions/bazel-ci/action.yml) is a composite action for
Bazel repositories. It checks out the repository without keeping credentials,
lints its workflows with a pinned `actionlint` release verified by SHA-256
(updated by hand, as Dependabot does not see the download), sets up Bazel and
runs the shared checks with `--lockfile_mode=error`: `bazel test //...` (exit
code 4, no test targets, counts as success because everything was still built),
the bazel-style format check (`//tools:format.check`) and Starlark lint
(`//tools:lint`), followed by an optional `extra` command.

With `pages_target`, it also builds that target, copies its single output
directory (found with `bazel cquery --output=files`; anything else fails) out of
`bazel-bin` and, on pushes to `main`, attests its provenance and uploads it as
the Pages artifact for a `deploy` job in the calling workflow to publish.

It is a composite action rather than a reusable workflow so its steps run inside
the caller's job and the required status check keeps the caller's job name
(`test` in Bazel repositories) instead of `<caller job> / <job>`. The caller
grants the job its permissions: `contents: read`, plus `id-token: write` and
`attestations: write` when deploying Pages.

```yaml
jobs:
  test:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      id-token: write
      attestations: write
    steps:
      - uses: benbirt/github-infra/.github/actions/bazel-ci@<commit sha> # <tag>
        with:
          pages_target: //site:public

  deploy:
    needs: test
    if: github.event_name == 'push' && github.ref == 'refs/heads/main'
    runs-on: ubuntu-latest
    permissions:
      pages: write
      id-token: write
    environment: github-pages
    steps:
      - uses: actions/deploy-pages@368f82528645a54fb793d4d04e342629a3f51346 # v5.0.1
```

A repository without Pages needs only the `test` job, with `contents: read` and
no `pages_target`.

| Input          | Default | Meaning                                                                                   |
| -------------- | ------- | ----------------------------------------------------------------------------------------- |
| `pages_target` | none    | Target whose output directory is the Pages site, such as `//site:public`.                 |
| `pages_flags`  | none    | Extra flags for building `pages_target`, separated by spaces, such as `--config=release`. |
| `extra`        | none    | Command to run after the shared checks (bazel-style uses it for its fixture test).        |

## Bazel updates

[`scheduled-bazel-updates.yml`](.github/workflows/scheduled-bazel-updates.yml)
runs [`bazel-updates.yml`](.github/workflows/bazel-updates.yml) daily and on
manual runs for every managed repository in `repos.jsonnet` with
`build: bazel`, passing that repository's `bazel_updates` and `auto_merge`
fields. Adding a Bazel repository to `repos.jsonnet` is enough; it needs no
workflow of its own.

`bazel-updates.yml` makes the updates that Dependabot cannot make, or whose
pull requests cannot pass CI. Dependabot's `bazel` updater evaluates
`MODULE.bazel` without the files that module extensions read (rules_js reads
`package.json`, gazelle's `go_deps` reads `go.mod`), so it fails wherever those
are used. Dependabot's `pip` updater edits requirements files without updating
`MODULE.bazel.lock`. Because rules_python's `pip` extension records each
requirement's URLs and hashes in that lockfile, those pull requests fail CI
under `--lockfile_mode=error`.

Each kind of update gets its own branch, `bazel-updates/<kind>`, and pull
request:

- `bazel-version`: the latest Bazel release, written to every file in
  `bazelversion_files`.
- `modules`: each `bazel_dep` in the root `MODULE.bazel` to the newest version
  in the Bazel Central Registry that is not yanked and not a pre-release.
- `node-version`: the newest Node in the major version already in use that
  the pinned rules_nodejs can fetch. It does nothing without rules_nodejs.
- `requirements`: each rules_python uv `lock` target in the `requirements`
  input, run to rewrite its output file with the newest allowed versions
  published at least three days ago (the Dependabot cooldown). It does nothing
  unless `requirements` names a target.
- `commits`: each `git_override` with a `commit` and a `remote`, moved to the
  head of the remote's default branch, on its own branch
  `bazel-updates/<module>`. It does nothing without such a `git_override`.

Bazel, module and Node versions only move forwards. `MODULE.bazel.lock` is refreshed with
`bazel mod deps --lockfile_mode=update`, and every `write_source_file` target
in the repository is run to update committed copies of generated files (such as
`tools/shared.bazelrc` from `bazel_style`). A branch that already holds the
same update on top of the default branch is left alone, so a pull request
waiting on CI is not restarted every day.

Only the root `MODULE.bazel` is edited. Modules nested in the repository (such
as integration-test workspaces) keep their own `bazel_dep` versions.

### Inputs

| Input                | Default                                                   | Meaning                                                                                                                                                                     |
| -------------------- | --------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `repository`         | calling repository                                        | The repository to update, as `owner/name`.                                                                                                                                  |
| `updates`            | `bazel-version modules node-version requirements commits` | Which of `bazel-version`, `modules`, `node-version`, `requirements` and `commits` to make, separated by spaces.                                                             |
| `skip_modules`       | none                                                      | Modules never to update, separated by spaces: neither their `bazel_dep` version nor their `git_override` commit. Modules named in an override never get a registry version. |
| `bazelversion_files` | `.bazelversion`                                           | The `.bazelversion` files to keep identical, separated by spaces. Glob patterns are expanded.                                                                               |
| `requirements`       | none                                                      | Labels of the rules_python uv `lock` targets to update, separated by spaces, such as `//schema:requirements`.                                                               |
| `auto_merge`         | `true`                                                    | Whether to turn on auto-merge (squash) once the pull request is opened.                                                                                                     |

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

[`dependabot-auto-merge.yml`](.github/workflows/dependabot-auto-merge.yml)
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

## Conformance

[`conformance.yml`](.github/workflows/conformance.yml) runs
[`tools/conformance/`](tools/conformance/) daily at 07:27 UTC, on pushes to
`main` that change `repos.jsonnet`, `tools/conformance/`, `go.mod`, `go.sum` or
`conformance.yml`, and on manual runs. The program reads files from each
managed repository's default branch through the GitHub API and checks that they
match `repos.jsonnet` and the shared setup:

- The package ecosystems in `.github/dependabot.yml` match `dependabot`.
- Workflow files in `.github/workflows/` are named `.yml`, not `.yaml`.
- No `bazel-updates` or `dependabot-auto-merge` workflow exists outside
  `github-infra`.
- Every action and reusable workflow referenced in `.github/workflows/` is
  pinned to a 40-character commit SHA, apart from local (`./` and `$/`) references,
  `docker://` images and entries in `tag_pinned`.
- For a Bazel repository whose sole required check is `test`, exactly one
  workflow runs `bazel-ci` in a `test` job, with `pages_target` matching
  `pages.target`, or unset when the repository has no `pages` entry.
- The targets passed to `tofu.yml` across the repository's workflows match
  `tofu`.
- For every Bazel repository, `.bazelrc` starts with
  `import %workspace%/tools/shared.bazelrc`, `tools/BUILD.bazel` copies
  `bazel_style`'s `shared.bazelrc`, and `.gitignore` ignores `bazel-*` and
  `.bazelrc.user`. `.gitignore` is checked here rather than generated.

The workflow builds `repos.json` and `//tools/conformance` in a job with no
tokens and uploads them; the check job downloads them and runs the binary in the
only step that receives `AUTOMATION_TOKEN`, so no Bazel or fetched build code
runs where the token is. `AUTOMATION_TOKEN` needs read access to every managed
repository, private ones included.

On differences, the workflow updates the body of the open `conformance` issue
titled `Conformance: repositories differ from repos.jsonnet`, opening one if
needed, and fails the run so GitHub sends a failure notification. Once a run
finds no differences, it closes that issue. The check is report-only: fix a
difference with a pull request in the repository concerned or a change to
`repos.jsonnet`.

To run it locally:

```sh
bazel build //:repos
OWNER=benbirt GH_TOKEN=<token> bazel run //tools/conformance -- -manifest "$PWD/bazel-bin/repos.json"
```
