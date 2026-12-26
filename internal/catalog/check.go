// Code generated from armilore/internal/catalog. DO NOT EDIT.
package catalog

import (
	"bytes"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"

	"golang.org/x/mod/semver"
)

var scriptRef = regexp.MustCompile(`(?m)(?:^|\s)(?:source|bash)\s+["']?(\.\.?/[a-zA-Z0-9./_-]+\.sh)`)

// Validate checks exactly the tree the panel would activate. The publishing
// CLI leaves panel empty, allowing future packages to target a newer release.
func Validate(root, panel string) ([]PackageManifest, error) {
	if err := checkTree(root); err != nil {
		return nil, err
	}
	entries, err := os.ReadDir(root)
	if err != nil {
		return nil, err
	}
	var products []PackageManifest
	for _, d := range entries {
		if !d.IsDir() || d.Name() == "shared" {
			continue
		}
		m, e := read(root, d.Name(), false)
		if e != nil {
			return nil, e
		}
		for _, target := range m.Targets() {
			if panel != "" && !target.Compatibility.SupportsPanel(panel) {
				return nil, fmt.Errorf("%s: incompatible panel version %s", target.ID, panel)
			}
		}
		products = append(products, m)
	}
	if len(products) == 0 {
		return nil, fmt.Errorf("empty catalog")
	}
	if err := ValidateGraph(products); err != nil {
		return nil, err
	}
	return products, nil
}

func checkTree(root string) error {
	if err := requireFile(root, "shared/scripts/common.sh"); err != nil {
		return err
	}
	count := 0
	var total int64
	return filepath.WalkDir(root, func(name string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(root, name)
		if err != nil {
			return err
		}
		path := filepath.ToSlash(rel)
		if d.Type()&os.ModeSymlink != 0 {
			return fmt.Errorf("%s: links are not allowed", path)
		}
		if d.IsDir() {
			files, e := os.ReadDir(name)
			if e != nil {
				return e
			}
			if len(files) == 0 {
				return fmt.Errorf("%s: empty directory", path)
			}
			return nil
		}
		if !AllowedPath(path) || strings.Contains(path, "..") || !d.Type().IsRegular() {
			return fmt.Errorf("%s: invalid catalog path", path)
		}
		info, e := d.Info()
		if e != nil {
			return e
		}
		count++
		total += info.Size()
		if count > 8000 || total > 60<<20 || info.Size() > 2<<20 || info.Size() == 0 {
			return fmt.Errorf("%s: empty file or size limit exceeded", path)
		}
		if strings.HasSuffix(path, ".sh") || strings.HasSuffix(path, ".md") {
			data, e := os.ReadFile(name)
			if e != nil {
				return e
			}
			if len(bytes.TrimSpace(data)) == 0 {
				return fmt.Errorf("%s: empty content", path)
			}
			if strings.HasSuffix(path, ".md") {
				if !bytes.HasPrefix(data, []byte("# ")) || len(data) < 60 {
					return fmt.Errorf("%s: incomplete documentation", path)
				}
				return nil
			}
			app, _, _ := strings.Cut(path, "/")
			for _, match := range scriptRef.FindAllSubmatch(data, -1) {
				ref := string(match[1])
				// Shared lifecycle helpers run with the application's directory as cwd.
				if ref == "./run.sh" && app == "shared" {
					continue
				}
				if (!strings.HasPrefix(ref, "./scripts/") && !strings.HasPrefix(ref, "../shared/scripts/")) || strings.Contains(ref[3:], "..") {
					return fmt.Errorf("%s: invalid script reference %s", path, ref)
				}
				if e = requireFile(filepath.Join(root, app), ref); e != nil {
					return fmt.Errorf("%s: %w", path, e)
				}
			}
		}
		return nil
	})
}

func unique(values []string, allowed ...string) bool {
	seen := map[string]bool{}
	for _, v := range values {
		if seen[v] || !packageName.MatchString(v) || len(allowed) > 0 && !slices.Contains(allowed, v) {
			return false
		}
		seen[v] = true
	}
	return true
}
func contract(m PackageManifest) error {
	c := m.Compatibility
	if !semver.IsValid("v"+c.MinPanel) || c.MaxPanel != "" && (!semver.IsValid("v"+c.MaxPanel) || semver.Compare("v"+c.MinPanel, "v"+c.MaxPanel) >= 0) ||
		len(c.OS) == 0 || !unique(c.OS, "linux") || len(c.Architectures) == 0 || !unique(c.Architectures, "amd64", "arm64") || !unique(c.Distributions) {
		return fmt.Errorf("%s: invalid compatibility range or platform", m.ID)
	}
	if !unique(m.Requires) || !unique(m.Conflicts) {
		return fmt.Errorf("%s: invalid dependency declarations", m.ID)
	}
	if !slices.Contains([]string{"installed", "running"}, m.Lifecycle.Verification) ||
		!slices.Contains([]string{"automatic", "automatic_and_manual", "none"}, m.Lifecycle.Rollback) {
		return fmt.Errorf("%s: invalid lifecycle", m.ID)
	}
	has := func(action string) bool {
		return slices.ContainsFunc(m.Actions, func(a ActionSchema) bool { return a.ID == action })
	}
	if !has("install") || has("rollback") != (m.Lifecycle.Rollback == "automatic_and_manual") {
		return fmt.Errorf("%s: lifecycle and actions disagree", m.ID)
	}
	for _, op := range m.Actions {
		if slices.Contains([]string{"upgrade", "rollback", "uninstall", "drop", "restore", "stop", "restart"}, op.ID) && !op.Destructive {
			return fmt.Errorf("%s: %s requires confirmation", m.ID, op.ID)
		}
		for _, locale := range []string{"zh-CN", "zh-TW", "en"} {
			if op.Label[locale] == "" {
				return fmt.Errorf("%s: %s missing %s label", m.ID, op.ID, locale)
			}
		}
		for _, field := range op.Fields {
			if !slices.Contains([]string{"text", "password", "multiple", "select"}, field.Type) {
				return fmt.Errorf("%s: unsupported field type %s", m.ID, field.Type)
			}
			if field.Type == "password" && (field.Default != "" || len(field.Options) > 0 || field.Choices != "" || op.Resource == field.Key) {
				return fmt.Errorf("%s: invalid secret field", m.ID)
			}
			if field.Type == "select" && len(field.Options) == 0 && field.Choices == "" {
				return fmt.Errorf("%s: missing options", m.ID)
			}
		}
	}
	return nil
}

// References are concrete deployment IDs. Missing targets, asymmetric
// conflicts, cycles and impossible transitive dependency sets are rejected.
func ValidateGraph(products []PackageManifest) error {
	targets := map[string]PackageManifest{}
	for _, p := range products {
		for _, t := range p.Targets() {
			if _, dup := targets[t.ID]; dup {
				return fmt.Errorf("duplicate deployment %s", t.ID)
			}
			targets[t.ID] = t
		}
	}
	for _, t := range targets {
		for _, id := range t.Conflicts {
			if other, ok := targets[id]; !ok || id == t.ID || !slices.Contains(other.Conflicts, t.ID) {
				return fmt.Errorf("%s: conflict with %s must exist and be symmetric", t.ID, id)
			}
		}
		required := map[string]bool{}
		var visit func(string) error
		visit = func(id string) error {
			if required[id] {
				return nil
			}
			entry, ok := targets[id]
			if !ok {
				return fmt.Errorf("%s: missing dependency %s", t.ID, id)
			}
			required[id] = true
			for _, other := range entry.Conflicts {
				if required[other] {
					return fmt.Errorf("%s: requires conflicting targets %s and %s", t.ID, id, other)
				}
			}
			for _, next := range entry.Requires {
				if next == t.ID {
					return fmt.Errorf("%s: dependency cycle", t.ID)
				}
				if err := visit(next); err != nil {
					return err
				}
			}
			return nil
		}
		if err := visit(t.ID); err != nil {
			return err
		}
	}
	return nil
}
