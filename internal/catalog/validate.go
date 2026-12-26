// Rules used to validate a published application package.
package catalog

import (
	"bytes"
	"encoding/xml"
	"fmt"
	"image/png"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"

	"go.yaml.in/yaml/v3"
)

var (
	versionName  = regexp.MustCompile(`^(0|[1-9][0-9]{0,7})\.(0|[1-9][0-9]{0,7})(\.(0|[1-9][0-9]{0,7}))?$`)
	IdentifierRe = regexp.MustCompile(`^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$`)
	VariableRe   = regexp.MustCompile(`^[a-z][a-z0-9_]{0,35}$`)

	packageName  = regexp.MustCompile(`^[a-z][a-z0-9]*(-[a-z0-9]+)*$`)
	scriptName   = regexp.MustCompile(`^[a-z][a-z0-9-]*\.sh$`)
	templateName = regexp.MustCompile(`^templates/[a-z][a-z0-9.-]*\.tmpl$`)
	versionAsset = regexp.MustCompile(`^[a-z][a-z0-9-]*\.(ini|conf|toml|json|yml)$`)
)

type Release struct {
	Default     bool     `yaml:"default,omitempty"`
	Files       []string `yaml:"files,omitempty"`
	Version     string   `yaml:"version"`
	ReleaseTag  string   `yaml:"release_tag"`
	Branch      string   `yaml:"branch"`
	Socket      string   `yaml:"socket"`
	Service     string   `yaml:"service"`
	Image       string   `yaml:"image"`
	DefaultPort uint16   `yaml:"default_port"`
	DefaultBind string   `yaml:"default_bind"`
	Mounts      []string `yaml:"mounts"`
}

// Numeric releases and calendar releases (for example MinIO) have different tag formats.
func validReleaseName(s string) bool {
	if versionName.MatchString(s) {
		return true
	}
	_, err := time.Parse("2006.01.02", s)
	return err == nil
}

func LoadVersion(dir, version string) (Release, error) {
	var v Release
	if !validReleaseName(version) || strings.Contains(version, "..") {
		return v, os.ErrInvalid
	}
	name := filepath.Join(dir, "versions", version, "data.yml")
	data, e := os.ReadFile(name)
	if e != nil {
		return v, e
	}
	d := yaml.NewDecoder(bytes.NewReader(data))
	d.KnownFields(true)
	if e = d.Decode(&v); e != nil {
		return v, fmt.Errorf("%s: %w", name, e)
	}
	if d.Decode(new(any)) != io.EOF || v.Version != version || v.ReleaseTag != "" && !IdentifierRe.MatchString(v.ReleaseTag) {
		return v, fmt.Errorf("invalid metadata in %s", name)
	}
	files, err := os.ReadDir(filepath.Dir(name))
	if err != nil {
		return v, err
	}
	if len(files) != len(v.Files)+1 {
		return v, fmt.Errorf("%s: files do not match version directory", name)
	}
	for _, f := range files {
		if f.Name() == "data.yml" {
			continue
		}
		if !slices.Contains(v.Files, f.Name()) || !versionAsset.MatchString(f.Name()) {
			return v, fmt.Errorf("%s: invalid asset %s", name, f.Name())
		}
		if err = requireFile(filepath.Dir(name), f.Name()); err != nil {
			return v, err
		}
	}
	return v, nil
}

func AllowedPath(path string) bool {
	if path == ".revision" {
		return true
	}
	app, rel, ok := strings.Cut(path, "/")
	if !ok || !packageName.MatchString(app) {
		return false
	}
	if app == "shared" {
		if f, ok := strings.CutPrefix(rel, "scripts/"); ok {
			return scriptName.MatchString(f)
		}
		f, ok := strings.CutPrefix(rel, "licenses/")
		return ok && strings.HasSuffix(f, ".txt") && packageName.MatchString(strings.TrimSuffix(f, ".txt"))
	}
	switch rel {
	case "data.yml", "logo.png", "logo.svg", "run.sh", "README.md", "README_en.md":
		return true
	}
	if templateName.MatchString(rel) {
		return true
	}
	if f, ok := strings.CutPrefix(rel, "scripts/"); ok {
		return scriptName.MatchString(f)
	}
	if f, ok := strings.CutPrefix(rel, "versions/"); ok {
		v, asset, ok := strings.Cut(f, "/")
		return ok && validReleaseName(v) && versionAsset.MatchString(asset)
	}
	return false
}

func requireFile(root, rel string) error {
	p := filepath.Join(root, rel)
	stat, err := os.Lstat(p)
	if err != nil {
		return err
	}
	if !stat.Mode().IsRegular() || stat.Size() == 0 {
		return fmt.Errorf("empty or invalid file %s", p)
	}
	return nil
}

func validateLogo(dir string) error {
	name := "logo.png"
	if _, e := os.Lstat(filepath.Join(dir, "logo.svg")); e == nil {
		if _, e := os.Lstat(filepath.Join(dir, name)); e == nil {
			return fmt.Errorf("%s: keep only one logo", dir)
		}
		name = "logo.svg"
	}
	if e := requireFile(dir, name); e != nil {
		return e
	}
	data, e := os.ReadFile(filepath.Join(dir, name))
	if e != nil {
		return e
	}
	if len(data) > 256*1024 {
		return fmt.Errorf("%s: logo exceeds 256 KiB", dir)
	}
	if name == "logo.png" {
		cfg, e := png.DecodeConfig(bytes.NewReader(data))
		if e != nil || cfg.Width != cfg.Height || cfg.Width < 32 || cfg.Width > 1024 {
			return fmt.Errorf("%s: invalid logo.png", dir)
		}
		_, e = png.Decode(bytes.NewReader(data))
		return e
	}
	d := xml.NewDecoder(bytes.NewReader(data))
	level := 0
	seen := false
	for {
		token, err := d.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return err
		}
		switch el := token.(type) {
		case xml.StartElement:
			if level == 0 {
				if seen || el.Name.Local != "svg" {
					return fmt.Errorf("%s: invalid SVG root", dir)
				}
				for _, attr := range el.Attr {
					if attr.Name.Local == "viewBox" {
						parts := strings.Fields(attr.Value)
						if len(parts) != 4 {
							return fmt.Errorf("%s: invalid SVG viewBox", dir)
						}
						w, err := strconv.ParseFloat(parts[2], 64)
						seen = err == nil && w > 0 && w <= 4096 && parts[2] == parts[3]
					}
				}
				if !seen {
					return fmt.Errorf("%s: expected square SVG viewBox", dir)
				}
			}
			level++
			if !slices.Contains([]string{"svg", "title", "desc", "path", "g", "rect", "circle", "ellipse", "line", "polygon", "polyline", "defs", "clipPath", "use", "radialGradient", "linearGradient", "stop", "mask"}, el.Name.Local) {
				return fmt.Errorf("%s: unsupported SVG element %s", dir, el.Name.Local)
			}
			for _, attr := range el.Attr {
				key := strings.ToLower(attr.Name.Local)
				val := strings.ToLower(strings.TrimSpace(attr.Value))
				if strings.HasPrefix(key, "on") || key == "href" && !strings.HasPrefix(val, "#") || strings.Contains(val, "url(") && !strings.HasPrefix(val, "url(#") {
					return fmt.Errorf("%s: unsupported SVG attribute %s", dir, key)
				}
			}
		case xml.EndElement:
			level--
		case xml.Directive:
			return fmt.Errorf("%s: SVG directives are not supported", dir)
		case xml.ProcInst:
			if el.Target != "xml" {
				return fmt.Errorf("%s: unsupported SVG processing instruction", dir)
			}
		case xml.CharData:
			if level == 0 && len(bytes.TrimSpace(el)) != 0 {
				return fmt.Errorf("%s: invalid SVG content", dir)
			}
		}
	}
	if !seen {
		return fmt.Errorf("%s: missing SVG root", dir)
	}
	return nil
}

func validatePackage(dir string, root PackageManifest) error {
	if !versionName.MatchString(root.Version) || !ValidMode(root.Deployment) || root.Group == "" || !slices.Contains([]string{"native", "runtime", "container"}, root.Kind) {
		return fmt.Errorf("%s: invalid deployment, group or kind", root.ID)
	}
	for _, name := range []string{"data.yml", "run.sh", "README.md", "README_en.md"} {
		if err := requireFile(dir, name); err != nil {
			return err
		}
	}
	if err := validateLogo(dir); err != nil {
		return err
	}
	if root.Deployment == "container" && !slices.Contains(root.Versions, root.DefaultVersion) {
		return fmt.Errorf("%s: default container version missing", root.ID)
	}
	entry, err := os.ReadFile(filepath.Join(dir, "run.sh"))
	if err != nil {
		return err
	}
	for _, target := range root.Targets() {
		if wb := target.Workbench; wb != nil {
			seen := map[string]bool{}
			for _, f := range wb.TuneFields {
				if !VariableRe.MatchString(f.Key) || seen[f.Key] || !slices.Contains([]string{"nginx", "php_ini", "ini", "section_ini", "postgres", "postgresql", "directive"}, f.Format) ||
					!slices.Contains([]string{"", "primary", "secondary"}, f.Target) || f.Target == "secondary" && wb.SecondaryConfigPath == "" {
					return fmt.Errorf("%s: invalid workbench field %q", target.ID, f.Key)
				}
				seen[f.Key] = true
			}
		}
		if err := contract(target); err != nil {
			return err
		}
		if len(root.Alternatives) > 0 && !bytes.Contains(entry, []byte("./scripts/"+target.Deployment+".sh")) {
			return fmt.Errorf("%s: missing deployment dispatch", target.ID)
		}
		for _, locale := range []string{"zh-CN", "zh-TW", "en"} {
			if target.Description[locale] == "" {
				return fmt.Errorf("%s: missing %s description", target.ID, locale)
			}
		}
		if len(root.Alternatives) > 0 {
			if err := requireFile(dir, "scripts/"+target.Deployment+".sh"); err != nil {
				return err
			}
		}
		if len(target.Actions) == 0 {
			return fmt.Errorf("%s: missing actions", target.ID)
		}
		ids := map[string]bool{}
		for _, a := range target.Actions {
			if !packageName.MatchString(a.ID) || ids[a.ID] {
				return fmt.Errorf("%s: invalid or duplicate action %q", target.ID, a.ID)
			}
			ids[a.ID] = true
			fields := map[string]bool{}
			for _, f := range a.Fields {
				if !VariableRe.MatchString(f.Key) || fields[f.Key] {
					return fmt.Errorf("%s: invalid field %s", a.ID, f.Key)
				}
				fields[f.Key] = true
				re, err := regexp.Compile("^(" + f.Pattern + ")$")
				if err != nil {
					return err
				}
				if f.Default != "" && (f.Pattern != "" && !re.MatchString(f.Default) || len(f.Options) > 0 && !slices.Contains(f.Options, f.Default)) {
					return fmt.Errorf("%s: invalid default for %s", a.ID, f.Key)
				}
				if a.ID == "install" && a.Resource == "version" && f.Key == "version" && !slices.Equal(f.Options, target.Versions) {
					return fmt.Errorf("%s: install choices do not match versions", target.ID)
				}
			}
			if a.Resource != "" && !fields[a.Resource] || a.RetryField != "" && !fields[a.RetryField] {
				return fmt.Errorf("%s: unknown field reference", a.ID)
			}
		}
		if inv := target.Inventory; inv != nil {
			for _, v := range append([]InventorySchema{*inv}, inv.Views...) {
				if len(v.Columns) == 0 {
					return fmt.Errorf("%s: missing inventory columns", target.ID)
				}
				for _, id := range append(slices.Clone(v.Actions), v.Create...) {
					if !ids[id] {
						return fmt.Errorf("%s: unknown inventory action %s", target.ID, id)
					}
				}
			}
		}
		if driver := target.Driver; driver != nil {
			if !templateName.MatchString(driver.Template) || driver.TemplatePackage != "" || !ids[driver.TestAction] || !ids[driver.ReloadAction] {
				return fmt.Errorf("%s: invalid driver template or action", target.ID)
			}
			if err := requireFile(dir, driver.Template); err != nil {
				return err
			}
		}
	}
	return nil
}
