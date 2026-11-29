// Known unarchived repositories in the benbirt GitHub account.
//
// `managed` repositories follow a shared scheme and record what varies between
// them. `unmanaged` repositories are left alone, each with a reason.
//
// `bazel build //:repos` compiles this file to bazel-bin/repos.json. See
// schema/repos.schema.json for the field definitions and defaults;
// `bazel test //...` checks the compiled JSON against it.

local fork = 'Fork kept for upstream pull requests.';

{
  managed: {
    'bazel-style': {
      description: "Shared formatting and lint configuration for benbirt's Bazel repositories",
      build: 'bazel',
      required_checks: ['test'],
      dependabot: ['npm', 'pip', 'github-actions'],
    },

    'benbirt.io': {
      description: 'Source of benbirt.io, my personal site',
      build: 'bazel',
      required_checks: ['build'],
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//site:public', domain: 'benbirt.io' },
      tofu: ['//infra:infra'],
    },

    eavesbard: {
      build: 'bazel',
      required_checks: ['build'],
      dependabot: ['npm', 'opentofu', 'github-actions'],
      pages: { target: '//src:site', domain: 'eavesbard.com' },
      tofu: ['//dns:dns', '//posthog:posthog'],
    },

    'flip7-scorecard': {
      description: 'A scorecard for the card game Flip 7, with With a Vengeance negative scores',
      build: 'bazel',
      required_checks: ['test'],
      dependabot: ['github-actions'],
      pages: { target: '//:public', domain: 'flip7.benbirt.io' },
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

    'github-infra': {
      // The Settings workflow does not plan Dependabot pull requests so
      // ADMIN_TOKEN never reaches them; an auto-merged provider update would
      // apply without a plan. Stays manual until issue #21 gives them a
      // read-only plan. As a side effect, this repository's Bazel updates also
      // wait for a person.
      auto_merge: false,
      description: 'Shared configuration for the benbirt GitHub account: the repository list, managed repository settings and reusable GitHub Actions workflows.',
      build: 'bazel',
      required_checks: ['lint'],
      dependabot: ['github-actions', 'pip', 'opentofu'],
      tofu: ['//github:github'],
    },

    cv: {
      visibility: 'private',
      build: 'none',
      required_checks: ['build'],
      dependabot: ['github-actions'],
    },

    posthog: {
      description: 'Common utilities for managing PostHog resources',
      build: 'bazel',
      required_checks: ['test'],
      dependabot: ['npm', 'opentofu', 'github-actions'],
    },

    rules_tofu: {
      description: 'Bazel rules for OpenTofu and Terraform configs',
      build: 'bazel',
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

    'song-of-time': {
      description: 'Declarative, reproducible, impermanent NixOS config for termina',
      visibility: 'private',
      build: 'nix',
      required_checks: ['termina', 'windfall'],
      dependabot: ['github-actions', 'gomod'],
    },

    'tlog-viewer': {
      description: 'A static viewer for transparency logs that verifies what it shows, in the browser. Currently covers the PAIC tlog-tiles logs.',
      build: 'bazel',
      required_checks: ['test'],
      dependabot: ['npm', 'gomod', 'opentofu', 'github-actions'],
      pages: { target: '//:site', domain: 'tlog.benbirt.io' },
      tofu: ['//posthog:posthog'],
    },
  },

  unmanaged: {
    C2SP: fork,
    'bazel-central-registry': fork,
    rules_tinygo: 'Fork; uses upstream workflows.',
    tessera: fork,
    'transparency-dev-formats': fork,
  },
}
