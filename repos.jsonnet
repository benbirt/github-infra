// Known unarchived repositories in the benbirt GitHub account.
//
// `managed` repositories follow a shared scheme and record what varies between
// them. `unmanaged` repositories are left alone, each with a reason.
//
// `bazel build //:repos` compiles this file to bazel-bin/repos.json. See
// schema/repos.schema.json for the field definitions and defaults;
// `bazel test //...` checks the compiled JSON against it.

local fork = 'Fork kept for upstream pull requests.';

// Defaults for Bazel repositories. Most run the shared bazel-ci action in a
// `test` job; entries with their own CI override `required_checks`.
local bazel = { build: 'bazel', required_checks: ['test'] };

{
  managed: {
    'bazel-style': bazel {
      description: "Shared formatting and lint configuration for benbirt's Bazel repositories",
      dependabot: ['npm', 'github-actions'],
      bazel_updates: { requirements: ['//djlint:requirements'] },
    },

    'benbirt.io': bazel {
      description: 'Source of benbirt.io, my personal site',
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//site:public', domain: 'benbirt.io' },
      tofu: ['//infra:infra'],
    },

    eavesbard: bazel {
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//src:site', domain: 'eavesbard.com' },
      tofu: ['//dns:dns', '//posthog:posthog'],
    },

    'flip7-scorecard': bazel {
      description: 'A scorecard for the card game Flip 7, with With a Vengeance negative scores',
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//:public', domain: 'flip7.benbirt.io' },
      tofu: ['//posthog:posthog'],
    },

    'git-witness': {
      // Without required checks, auto-merge would merge Dependabot pull
      // requests at once, untested. Stays manual until it has a check that
      // tests the cosign action.
      auto_merge: false,
      build: 'none',
      // Its only workflow responds to issues, so nothing runs on pull requests.
      required_checks: [],
      dependabot: ['github-actions'],
      // The cosign workflow commits each checkpoint directly to main.
      direct_pushes: true,
    },

    'github-infra': bazel {
      description: 'Shared configuration for the benbirt GitHub account: the repository list, managed repository settings and reusable GitHub Actions workflows.',
      dependabot: ['github-actions', 'opentofu', 'gomod'],
      bazel_updates: { requirements: ['//schema:requirements'] },
      tofu: ['//github:github'],
    },

    intervals: bazel {
      description: 'An interval timer for gym workouts',
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//:public', domain: 'intervals.benbirt.io' },
      tofu: ['//posthog:posthog'],
    },

    cv: {
      visibility: 'private',
      build: 'none',
      required_checks: ['build'],
      dependabot: ['github-actions'],
    },

    posthog: bazel {
      description: 'Common utilities for managing PostHog resources',
      dependabot: ['npm', 'opentofu', 'github-actions'],
    },

    rules_tofu: bazel {
      // Documented with release tags; pin changes are only tested on a release,
      // and whether BCR's attestation checks accept a commit pin is unverified.
      tag_pinned: [
        'bazel-contrib/.github/.github/workflows/release_ruleset.yaml',
        'bazel-contrib/publish-to-bcr/.github/workflows/publish.yaml',
      ],
      description: 'Bazel rules for OpenTofu and Terraform configs',
      // Keeps its own CI: bazel-ci does not cover its OS/Bazel matrix or lint.
      required_checks: [
        'lint',
        'build-and-test (ubuntu-latest, pinned)',
        'build-and-test (ubuntu-latest, 8.5.0)',
        'build-and-test (macos-latest, pinned)',
        'build-and-test (macos-latest, 8.5.0)',
      ],
      dependabot: ['gomod', 'opentofu', 'github-actions'],
      bazel_updates: {
        // Non-dev dependencies set version floors for downstream modules: under
        // Bazel's minimal version selection, bumping them forces those versions
        // on users.
        skip_modules: ['platforms', 'rules_go', 'gazelle'],
        // CI requires nested workspaces' .bazelversion files to match the root.
        bazelversion_files: [
          '.bazelversion',
          'e2e/*/.bazelversion',
          'tests/integration/*/.bazelversion',
        ],
      },
    },

    'skyjo-scorecard': bazel {
      description: 'A scorecard for the card game Skyjo',
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//:public', domain: 'skyjo.benbirt.io' },
      tofu: ['//posthog:posthog'],
    },

    'song-of-time': {
      description: 'Declarative, reproducible, impermanent NixOS config for termina',
      visibility: 'private',
      build: 'nix',
      required_checks: ['termina', 'windfall'],
      dependabot: ['github-actions', 'gomod'],
    },

    'tlog-viewer': bazel {
      description: 'A static viewer for transparency logs that verifies what it shows, in the browser. Currently covers the PAIC tlog-tiles logs.',
      dependabot: ['npm', 'gomod', 'opentofu', 'github-actions'],
      pages: { target: '//web:site', domain: 'tlog.benbirt.io' },
      tofu: ['//posthog:posthog'],
    },
  },

  unmanaged: {
    C2SP: fork,
    'bazel-central-registry': fork,
    tessera: fork,
    'transparency-dev-formats': fork,
  },
}
