// Reads the same version directories consumed by the Rust panel.
package catalog

import (
	"bytes"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"

	"go.yaml.in/yaml/v3"
	"golang.org/x/mod/semver"
)

func ValidMode(mode string) bool {
	return mode == "standalone" || mode == "system" || mode == "container"
}

func releaseVersion(v string) string {
	parts := strings.Split(v, ".")
	for i, n := range parts {
		if trimmed := strings.TrimLeft(n, "0"); trimmed != "" {
			parts[i] = trimmed
		} else {
			parts[i] = "0"
		}
	}
	return "v" + strings.Join(parts, ".")
}

func panelVersion(v string) string {
	return "v" + strings.TrimPrefix(v, "v")
}

func (c Compatibility) SupportsPanel(version string) bool {
	v := panelVersion(version)
	return semver.IsValid(v) && semver.Compare(v, panelVersion(c.MinPanel)) >= 0 &&
		(c.MaxPanel == "" || semver.Compare(v, panelVersion(c.MaxPanel)) < 0)
}

func (c Compatibility) SupportsHost(osName, arch, distribution string) bool {
	return slices.Contains(c.OS, osName) && slices.Contains(c.Architectures, arch) &&
		(len(c.Distributions) == 0 || slices.Contains(c.Distributions, distribution))
}

// ReadInstalled is also used to read an already installed, pre-v1 catalog
// during panel-only upgrades. Such a catalog is never accepted for publication.
func ReadInstalled(dir, id, panel string) (PackageManifest, error) {
	m, err := read(dir, id, true)
	if err != nil {
		return m, err
	}
	if m.SchemaVersion > 0 {
		for _, target := range m.Targets() {
			if !target.Compatibility.SupportsPanel(panel) {
				return m, fmt.Errorf("%s: incompatible with Armilore %s", target.ID, panel)
			}
		}
	}
	return m, nil
}

func read(dir, id string, legacy bool) (PackageManifest, error) {
	var m PackageManifest
	if !IdentifierRe.MatchString(id) || id == "shared" {
		return m, os.ErrInvalid
	}
	name := filepath.Join(dir, id, "data.yml")
	data, err := os.ReadFile(name)
	if err != nil {
		return m, err
	}
	d := yaml.NewDecoder(bytes.NewReader(data))
	d.KnownFields(true)
	if err = d.Decode(&m); err != nil {
		return m, fmt.Errorf("%s: %w", name, err)
	}
	if d.Decode(new(any)) != io.EOF || m.ID != id || m.Name == "" || m.Version == "" {
		return m, fmt.Errorf("%s: invalid identity or extra document", name)
	}
	m.AppID = id
	if m.Capabilities == nil {
		m.Capabilities = []string{}
	}
	if m.SchemaVersion == 0 && legacy && !bytes.Contains(data, []byte("schema_version:")) {
		// Only catalogs from before the shared directory layout may omit a schema.
		if _, e := os.Stat(filepath.Join(dir, "shared", "scripts", "common.sh")); errors.Is(e, os.ErrNotExist) {
			if len(m.Alternatives) > 0 {
				return m, fmt.Errorf("%s: unversioned alternatives", id)
			}
			return m, nil
		}
		// The preceding grouped release used lists in the root manifest.
		if m.Compatibility.MinPanel == "" && m.Lifecycle.Rollback == "" && len(m.Requires)+len(m.Conflicts) == 0 && validLegacy(m) {
			return m, nil
		}
	}
	if m.SchemaVersion != SchemaVersion {
		return m, fmt.Errorf("%s: unsupported schema_version %d (expected %d)", id, m.SchemaVersion, SchemaVersion)
	}
	if !packageName.MatchString(id) || len(id) > 112 || !ValidMode(m.Deployment) {
		return m, fmt.Errorf("%s: invalid package ID or deployment", id)
	}
	seen := map[string]bool{m.Deployment: true}
	for _, a := range m.Alternatives {
		if !ValidMode(a.Deployment) || seen[a.Deployment] {
			return m, fmt.Errorf("%s: invalid or duplicate deployment %s", id, a.Deployment)
		}
		seen[a.Deployment] = true
	}
	if m.Versions != nil {
		return m, fmt.Errorf("%s: versions are discovered from versions/*/data.yml", id)
	}
	if err = m.discover(filepath.Join(dir, id)); err != nil {
		return m, fmt.Errorf("%s: %w", id, err)
	}
	if err = validatePackage(filepath.Join(dir, id), m); err != nil {
		return m, err
	}
	return m, nil
}
func validLegacy(m PackageManifest) bool {
	if !ValidMode(m.Deployment) {
		return false
	}
	for _, v := range m.Alternatives {
		if !ValidMode(v.Deployment) || v.Compatibility.MinPanel != "" || v.Lifecycle.Rollback != "" {
			return false
		}
	}
	return true
}

func (m *PackageManifest) discover(dir string) error {
	dirs, err := os.ReadDir(filepath.Join(dir, "versions"))
	if err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	tags := map[string]bool{}
	for _, d := range dirs {
		if !d.IsDir() || !validReleaseName(d.Name()) {
			return fmt.Errorf("invalid version directory %q", d.Name())
		}
		v, err := LoadVersion(dir, d.Name())
		if err != nil {
			return err
		}
		if m.Deployment == "standalone" {
			if v.ReleaseTag == "" {
				v.ReleaseTag = "pkg-" + m.ID + "-" + v.Version
			}
			if tags[v.ReleaseTag] || !(v.ReleaseTag == "pkg-"+m.ID || strings.HasPrefix(v.ReleaseTag, "pkg-"+m.ID+"-")) {
				return fmt.Errorf("invalid or duplicate release tag %q", v.ReleaseTag)
			}
			tags[v.ReleaseTag] = true
		}
		if v.Default {
			if m.DefaultVersion != "" {
				return errors.New("multiple default versions")
			}
			m.DefaultVersion = v.Version
		}
		if m.Deployment == "container" {
			if v.Image == "" {
				return errors.New("missing container image")
			}
			raw, e := os.ReadFile(filepath.Join(dir, "versions", v.Version, "docker-compose.yml"))
			if e != nil {
				return e
			}
			var compose struct{ Services map[string]any }
			if yaml.Unmarshal(raw, &compose) != nil || len(compose.Services) == 0 {
				return fmt.Errorf("%s: invalid compose file", v.Version)
			}
		}
		m.Releases = append(m.Releases, v)
	}
	slices.SortFunc(m.Releases, func(a, b Release) int { return semver.Compare(releaseVersion(a.Version), releaseVersion(b.Version)) })
	for i, v := range m.Releases {
		if i > 0 && semver.Compare(releaseVersion(v.Version), releaseVersion(m.Releases[i-1].Version)) == 0 {
			return fmt.Errorf("equivalent versions %s and %s", m.Releases[i-1].Version, v.Version)
		}
		m.Versions = append(m.Versions, v.Version)
	}
	if m.DefaultVersion == "" && len(m.Versions) > 0 {
		m.DefaultVersion = m.Versions[len(m.Versions)-1]
	}
	for i := range m.Actions {
		a := &m.Actions[i]
		for j := range a.Fields {
			f := &a.Fields[j]
			if f.Choices == "catalog/versions" {
				if f.Options != nil || f.Pattern != "" || len(m.Versions) == 0 || f.Default != "" {
					return fmt.Errorf("%s.%s: version choices must come from version directories", a.ID, f.Key)
				}
				f.Options = slices.Clone(m.Versions)
				f.Choices = ""
				f.Default = m.DefaultVersion
			}
			if f.VersionDefault {
				if f.Default != "" || m.DefaultVersion == "" {
					return fmt.Errorf("%s.%s: invalid version_default", a.ID, f.Key)
				}
				f.Default = m.DefaultVersion
			}
			if f.Key == "version" && a.Resource == "version" && len(m.Versions) > 0 {
				if f.Pattern != "" {
					return fmt.Errorf("%s: hardcoded version pattern", a.ID)
				}
				if a.ID == "install" && !slices.Equal(f.Options, m.Versions) {
					return errors.New("use choices: catalog/versions for installation")
				}
			}
		}
	}
	return nil
}
