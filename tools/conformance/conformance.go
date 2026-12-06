package main

import (
	"fmt"
	"path"
	"regexp"
	"slices"
	"strings"

	"gopkg.in/yaml.v3"
)

type manifest struct {
	Managed map[string]repo `json:"managed"`
}

type repo struct {
	Build          string   `json:"build"`
	RequiredChecks []string `json:"required_checks"`
	Dependabot     []string `json:"dependabot"`
	Pages          *struct {
		Target string `json:"target"`
	} `json:"pages"`
	Tofu      []string `json:"tofu"`
	TagPinned []string `json:"tag_pinned"`
}

// fetcher reads a repository's default branch. A missing file returns
// ("", false, nil) and a missing directory returns (nil, nil); errors are
// reserved for API or transport failures. dir lists the file paths in path.
type fetcher interface {
	file(repo, path string) (string, bool, error)
	dir(repo, path string) ([]string, error)
}

type dependabotConfig struct {
	Updates []struct {
		Ecosystem string `yaml:"package-ecosystem"`
	} `yaml:"updates"`
}

type step struct {
	Uses string            `yaml:"uses"`
	With map[string]string `yaml:"with"`
}

type workflow struct {
	Jobs map[string]struct {
		Uses  string            `yaml:"uses"`
		With  map[string]string `yaml:"with"`
		Steps []step            `yaml:"steps"`
	} `yaml:"jobs"`
}

var (
	pinned        = regexp.MustCompile(`@[0-9a-f]{40}$`)
	bazelCI       = regexp.MustCompile(`/\.github/actions/bazel-ci(@|$)`)
	tofuWorkflow  = regexp.MustCompile(`/\.github/workflows/tofu\.yml(@|$)`)
	centralCopies = []string{"bazel-updates", "dependabot-auto-merge"}
	sharedBazelrc = regexp.MustCompile(`"(@bazel_style)?//bazelrc:shared\.bazelrc"`)
)

const sharedImport = "import %workspace%/tools/shared.bazelrc"

// check compares repository name against its manifest entry r and returns one
// "<name>: <difference>" finding per mismatch. Missing or malformed repository
// files are reported as findings; a non-nil error means f failed.
func check(name string, r repo, f fetcher) ([]string, error) {
	var findings []string
	add := func(format string, args ...any) {
		findings = append(findings, name+": "+fmt.Sprintf(format, args...))
	}

	text, _, err := f.file(name, ".github/dependabot.yml")
	if err != nil {
		return nil, err
	}
	var dc dependabotConfig
	if err := yaml.Unmarshal([]byte(text), &dc); err != nil {
		add(".github/dependabot.yml does not parse: %v", err)
	}
	var have []string
	for _, u := range dc.Updates {
		have = append(have, u.Ecosystem)
	}
	if got, want := set(have), set(r.Dependabot); got != want {
		add("dependabot.yml updates %s; repos.jsonnet lists %s", orNone(got), orNone(want))
	}

	paths, err := f.dir(name, ".github/workflows")
	if err != nil {
		return nil, err
	}
	var pagesTargets, tofuTargets []string
	for _, p := range paths {
		if ext := path.Ext(p); ext != ".yml" && ext != ".yaml" {
			continue
		}
		if path.Ext(p) == ".yaml" {
			add("%s should be named .yml, like every other workflow", p)
		}
		if name != "github-infra" && slices.Contains(centralCopies, strings.TrimSuffix(path.Base(p), path.Ext(p))) {
			add("%s duplicates a workflow that github-infra runs for every repository", p)
		}
		text, _, err := f.file(name, p)
		if err != nil {
			return nil, err
		}
		var w workflow
		if err := yaml.Unmarshal([]byte(text), &w); err != nil {
			add("%s does not parse: %v", p, err)
			continue
		}
		for id, job := range w.Jobs {
			uses := []string{job.Uses}
			for _, s := range job.Steps {
				uses = append(uses, s.Uses)
			}
			for _, u := range uses {
				if u == "" || strings.HasPrefix(u, "./") || strings.HasPrefix(u, "$/") || strings.HasPrefix(u, "docker://") || pinned.MatchString(u) {
					continue
				}
				if action, _, _ := strings.Cut(u, "@"); !slices.Contains(r.TagPinned, action) {
					add("%s uses %s, which is not pinned to a commit", p, u)
				}
			}
			if tofuWorkflow.MatchString(job.Uses) {
				tofuTargets = append(tofuTargets, job.With["target"])
			}
			if id != "test" {
				continue
			}
			for _, s := range job.Steps {
				if bazelCI.MatchString(s.Uses) {
					pagesTargets = append(pagesTargets, s.With["pages_target"])
				}
			}
		}
	}

	if r.Build == "bazel" && slices.Equal(r.RequiredChecks, []string{"test"}) {
		want := ""
		if r.Pages != nil {
			want = r.Pages.Target
		}
		switch len(pagesTargets) {
		case 0:
			add("no workflow runs the bazel-ci action in a job named test")
		case 1:
			if pagesTargets[0] != want {
				add("bazel-ci builds pages_target %s; repos.jsonnet says %s", orNone(pagesTargets[0]), orNone(want))
			}
		default:
			add("%d workflows run the bazel-ci action in a job named test", len(pagesTargets))
		}
	}

	if got, want := set(tofuTargets), set(r.Tofu); got != want {
		add("tofu.yml is called for %s; repos.jsonnet lists %s", orNone(got), orNone(want))
	}

	if r.Build == "bazel" {
		bazelrc, _, err := f.file(name, ".bazelrc")
		if err != nil {
			return nil, err
		}
		if firstSetting(bazelrc) != sharedImport {
			add(".bazelrc does not start with %s", sharedImport)
		}
		build, _, err := f.file(name, "tools/BUILD.bazel")
		if err != nil {
			return nil, err
		}
		if !sharedBazelrc.MatchString(build) {
			add("tools/BUILD.bazel does not copy @bazel_style//bazelrc:shared.bazelrc")
		}
		gitignore, _, err := f.file(name, ".gitignore")
		if err != nil {
			return nil, err
		}
		lines := strings.Split(gitignore, "\n")
		if !slices.Contains(lines, "bazel-*") && !slices.Contains(lines, "/bazel-*") {
			add(".gitignore does not ignore bazel-*")
		}
		if !slices.Contains(lines, ".bazelrc.user") {
			add(".gitignore does not ignore .bazelrc.user")
		}
	}

	return findings, nil
}

func set(items []string) string {
	s := slices.Clone(items)
	slices.Sort(s)
	return strings.Join(slices.Compact(s), " ")
}

func orNone(s string) string {
	if s == "" {
		return "none"
	}
	return s
}

func firstSetting(bazelrc string) string {
	for _, line := range strings.Split(bazelrc, "\n") {
		line = strings.TrimSpace(line)
		if line != "" && !strings.HasPrefix(line, "#") {
			return line
		}
	}
	return ""
}
