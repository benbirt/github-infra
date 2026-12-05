package main

import (
	"slices"
	"strings"
	"testing"
)

type fakeRepo map[string]string

type fake map[string]fakeRepo

func (f fake) file(repo, path string) (string, bool, error) {
	text, ok := f[repo][path]
	return text, ok, nil
}

func (f fake) dir(repo, dir string) ([]string, error) {
	var paths []string
	for p := range f[repo] {
		if strings.HasPrefix(p, dir+"/") {
			paths = append(paths, p)
		}
	}
	slices.Sort(paths)
	return paths, nil
}

func site() fakeRepo {
	return fakeRepo{
		".github/dependabot.yml": "version: 2\nupdates:\n  - package-ecosystem: github-actions\n  - package-ecosystem: npm\n",
		".github/workflows/ci.yaml": `jobs:
  test:
    steps:
      - uses: benbirt/github-infra/.github/actions/bazel-ci@0123 # v2.1.1
        with:
          pages_target: //site:public
`,
		".github/workflows/infra.yml": `jobs:
  infra:
    uses: benbirt/github-infra/.github/workflows/tofu.yml@0123 # v2.0.0
    with:
      target: //infra:infra
`,
		".bazelrc":          "import %workspace%/tools/shared.bazelrc\n\ncommon --foo\n",
		"tools/BUILD.bazel": `files = {"shared.bazelrc": "@bazel_style//bazelrc:shared.bazelrc"}`,
		".gitignore":        "/bazel-*\n.bazelrc.user\n",
	}
}

func siteRepo() repo {
	r := repo{
		Build:          "bazel",
		RequiredChecks: []string{"test"},
		Dependabot:     []string{"npm", "github-actions"},
		Tofu:           []string{"//infra:infra"},
	}
	r.Pages = &struct {
		Target string `json:"target"`
	}{Target: "//site:public"}
	return r
}

func TestConforming(t *testing.T) {
	findings, err := check("site", siteRepo(), fake{"site": site()})
	if err != nil {
		t.Fatal(err)
	}
	if len(findings) != 0 {
		t.Errorf("findings = %q, want none", findings)
	}
}

func TestDifferences(t *testing.T) {
	for _, tc := range []struct {
		name string
		edit func(fakeRepo, *repo)
		want string
	}{
		{"dependabot", func(f fakeRepo, r *repo) { r.Dependabot = []string{"github-actions"} },
			"site: dependabot.yml updates github-actions npm; repos.jsonnet lists github-actions"},
		{"central copy", func(f fakeRepo, r *repo) { f[".github/workflows/bazel-updates.yaml"] = "jobs: {}\n" },
			"site: .github/workflows/bazel-updates.yaml duplicates a workflow that github-infra runs for every repository"},
		{"no ci", func(f fakeRepo, r *repo) { delete(f, ".github/workflows/ci.yaml") },
			"site: no workflow runs the bazel-ci action in a job named test"},
		{"pages", func(f fakeRepo, r *repo) { r.Pages.Target = "//:other" },
			"site: bazel-ci builds pages_target //site:public; repos.jsonnet says //:other"},
		{"tofu", func(f fakeRepo, r *repo) { r.Tofu = append(r.Tofu, "//dns:dns") },
			"site: tofu.yml is called for //infra:infra; repos.jsonnet lists //dns:dns //infra:infra"},
		{"bazelrc", func(f fakeRepo, r *repo) { f[".bazelrc"] = "common --foo\n" },
			"site: .bazelrc does not start with import %workspace%/tools/shared.bazelrc"},
		{"copy", func(f fakeRepo, r *repo) { f["tools/BUILD.bazel"] = "" },
			"site: tools/BUILD.bazel does not copy @bazel_style//bazelrc:shared.bazelrc"},
		{"gitignore", func(f fakeRepo, r *repo) { f[".gitignore"] = "bazel-*\n" },
			"site: .gitignore does not ignore .bazelrc.user"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			f, r := site(), siteRepo()
			tc.edit(f, &r)
			findings, err := check("site", r, fake{"site": f})
			if err != nil {
				t.Fatal(err)
			}
			if !slices.Equal(findings, []string{tc.want}) {
				t.Errorf("findings = %q, want %q", findings, []string{tc.want})
			}
		})
	}
}
