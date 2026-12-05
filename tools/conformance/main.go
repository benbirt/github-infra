// Command conformance checks each managed repository's default branch against
// the compiled repos.json manifest and prints one "- <repo>: <difference>" line
// per finding. See README.md for the list of checks.
//
// Usage:
//
//	OWNER=<owner> GH_TOKEN=<token> conformance -manifest <repos.json>
//
// Exit codes:
//
//	0  all repositories match
//	1  one or more repositories differ
//	2  usage, manifest or GitHub API error
package main

import (
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"slices"
	"strings"
)

type github struct {
	owner, token string
	client       *http.Client
}

func (g github) get(repo, path, accept string) ([]byte, bool, error) {
	u := fmt.Sprintf("https://api.github.com/repos/%s/%s/contents/%s", url.PathEscape(g.owner), url.PathEscape(repo), path)
	req, err := http.NewRequest(http.MethodGet, u, nil)
	if err != nil {
		return nil, false, err
	}
	req.Header.Set("Accept", accept)
	req.Header.Set("Authorization", "Bearer "+g.token)
	req.Header.Set("X-GitHub-Api-Version", "2022-11-28")
	resp, err := g.client.Do(req)
	if err != nil {
		return nil, false, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, false, err
	}
	switch resp.StatusCode {
	case http.StatusOK:
		return body, true, nil
	case http.StatusNotFound:
		return nil, false, nil
	default:
		return nil, false, fmt.Errorf("%s/%s: %s: %s", repo, path, resp.Status, strings.TrimSpace(string(body)))
	}
}

func (g github) file(repo, path string) (string, bool, error) {
	body, ok, err := g.get(repo, path, "application/vnd.github.raw+json")
	return string(body), ok, err
}

func (g github) dir(repo, path string) ([]string, error) {
	body, ok, err := g.get(repo, path, "application/vnd.github+json")
	if err != nil || !ok {
		return nil, err
	}
	var entries []struct {
		Path string `json:"path"`
		Type string `json:"type"`
	}
	if err := json.Unmarshal(body, &entries); err != nil {
		return nil, fmt.Errorf("%s/%s: %w", repo, path, err)
	}
	var paths []string
	for _, e := range entries {
		if e.Type == "file" {
			paths = append(paths, e.Path)
		}
	}
	return paths, nil
}

func main() {
	manifestPath := flag.String("manifest", "", "the compiled list of repositories, repos.json")
	flag.Parse()
	owner, token := os.Getenv("OWNER"), os.Getenv("GH_TOKEN")
	if *manifestPath == "" || owner == "" || token == "" {
		fmt.Fprintln(os.Stderr, "usage: OWNER=<owner> GH_TOKEN=<token> conformance -manifest <repos.json>")
		os.Exit(2)
	}
	if err := run(*manifestPath, github{owner: owner, token: token, client: http.DefaultClient}); err != nil {
		var differ errDiffer
		if errors.As(err, &differ) {
			os.Exit(1)
		}
		fmt.Fprintln(os.Stderr, "conformance:", err)
		os.Exit(2)
	}
}

type errDiffer struct{}

func (errDiffer) Error() string { return "repositories differ" }

func run(manifestPath string, f fetcher) error {
	data, err := os.ReadFile(manifestPath)
	if err != nil {
		return err
	}
	var m manifest
	if err := json.Unmarshal(data, &m); err != nil {
		return fmt.Errorf("%s: %w", manifestPath, err)
	}
	names := make([]string, 0, len(m.Managed))
	for name := range m.Managed {
		names = append(names, name)
	}
	slices.Sort(names)
	var all []string
	for _, name := range names {
		findings, err := check(name, m.Managed[name], f)
		if err != nil {
			return err
		}
		all = append(all, findings...)
	}
	for _, finding := range all {
		fmt.Println("- " + finding)
	}
	if len(all) > 0 {
		return errDiffer{}
	}
	return nil
}
