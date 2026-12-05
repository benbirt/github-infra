#!/usr/bin/env bash
# Checks every managed repository's default branch against a compiled
# repos.json manifest via the GitHub API. Read-only: prints one
# "- <repo>: <difference>" line per finding and exits 1 if there are any.
#
# Usage:
#   OWNER=benbirt GH_TOKEN=... tools/conformance.sh bazel-bin/repos.json
#
# Needs gh, jq and yq, and a token that can read every managed repository,
# private ones included. Checks Dependabot ecosystems, workflow setup and,
# for Bazel repositories, .bazelrc, tools/BUILD.bazel and .gitignore.

set -o errexit -o nounset -o pipefail

manifest=$1
owner=${OWNER:?OWNER is not set}

findings=()
add() { findings+=("$1: $2"); }

# Missing files return empty output so the caller records a finding rather than
# aborting the script.
file() { gh api "repos/$owner/$1/contents/$2" --jq .content 2>/dev/null | base64 -d 2>/dev/null || true; }

for name in $(jq -r '.managed | keys[]' "$manifest"); do
  repo=$(jq -c --arg n "$name" '.managed[$n]' "$manifest")
  build=$(jq -r '.build' <<<"$repo")

  want=$(jq -r '.dependabot | unique | join(" ")' <<<"$repo")
  have=$(file "$name" .github/dependabot.yml | yq -r '[.updates[]."package-ecosystem"] | unique | sort | join(" ")' 2>/dev/null || true)
  [ "$want" = "$have" ] || add "$name" "dependabot.yml updates ${have:-nothing}; repos.jsonnet lists $want"

  workflows=$(gh api "repos/$owner/$name/contents/.github/workflows" --jq '.[] | select(.name | test("\\.ya?ml$")) | .path' 2>/dev/null || true)
  ci_targets=()
  tofu_targets=()
  for path in $workflows; do
    content=$(file "$name" "$path")
    case "$path" in
      */bazel-updates.yaml | */bazel-updates.yml | */dependabot-auto-merge.yaml | */dependabot-auto-merge.yml)
        [ "$name" = github-infra ] || add "$name" "$path duplicates a workflow that github-infra runs for every repository"
        ;;
    esac
    # "-" marks a bazel-ci call with no pages_target so the empty-line guard
    # below does not drop it.
    while IFS= read -r line; do
      [ -n "$line" ] && ci_targets+=("$line")
    done < <(yq -r '.jobs.test.steps[]? | select(.uses // "" | test("/\\.github/actions/bazel-ci")) | (.with.pages_target // "-")' <<<"$content" 2>/dev/null || true)
    while IFS= read -r line; do
      [ -n "$line" ] && tofu_targets+=("$line")
    done < <(yq -r '.jobs[] | select(.uses // "" | test("/\\.github/workflows/tofu\\.yml")) | .with.target' <<<"$content" 2>/dev/null || true)
  done

  # Bazel repositories with custom CI override required_checks and are exempt
  # from the bazel-ci check.
  if [ "$build" = bazel ] && [ "$(jq -c '.required_checks' <<<"$repo")" = '["test"]' ]; then
    want_pages=$(jq -r '.pages.target // "-"' <<<"$repo")
    case "${#ci_targets[@]}" in
      0) add "$name" "no workflow runs the bazel-ci action in a job named test" ;;
      1) [ "${ci_targets[0]}" = "$want_pages" ] || add "$name" "bazel-ci builds pages_target ${ci_targets[0]}; repos.jsonnet says $want_pages" ;;
      *) add "$name" "${#ci_targets[@]} workflows run the bazel-ci action in a job named test" ;;
    esac
  fi

  want_tofu=$(jq -r '.tofu // [] | sort | join(" ")' <<<"$repo")
  have_tofu=$(printf '%s\n' "${tofu_targets[@]+"${tofu_targets[@]}"}" | grep -v '^$' | sort | paste -sd ' ' || true)
  [ "$want_tofu" = "$have_tofu" ] || add "$name" "tofu.yml is called for ${have_tofu:-no targets}; repos.jsonnet lists ${want_tofu:-none}"

  if [ "$build" = bazel ]; then
    bazelrc=$(file "$name" .bazelrc)
    first=$(grep -v '^\s*\(#\|$\)' <<<"$bazelrc" | sed -n 1p || true)
    [ "$first" = "import %workspace%/tools/shared.bazelrc" ] || add "$name" ".bazelrc does not start with import %workspace%/tools/shared.bazelrc"
    tools_build=$(file "$name" tools/BUILD.bazel)
    # bazel-style references its own //bazelrc:shared.bazelrc without the
    # @bazel_style prefix.
    grep -qE '"(@bazel_style)?//bazelrc:shared.bazelrc"' <<<"$tools_build" || add "$name" "tools/BUILD.bazel does not copy @bazel_style//bazelrc:shared.bazelrc"
    # .gitignore stays hand-written per repository, so check the Bazel entries
    # here rather than generating the file.
    gitignore=$(file "$name" .gitignore)
    grep -qxE '/?bazel-\*' <<<"$gitignore" || add "$name" ".gitignore does not ignore bazel-*"
    grep -qx '.bazelrc.user' <<<"$gitignore" || add "$name" ".gitignore does not ignore .bazelrc.user"
  fi
done

if [ "${#findings[@]}" -gt 0 ]; then
  printf -- '- %s\n' "${findings[@]}"
  exit 1
fi
