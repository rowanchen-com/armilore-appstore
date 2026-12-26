// Publisher-side schema. Keep YAML names aligned with the Rust catalog types.
// Package catalog defines the Armilore application protocol used by the
// panel and by the standalone publisher. It does not execute hooks.
package catalog

const SchemaVersion = 1

type Labels map[string]string

type FieldSchema struct {
	VersionDefault bool              `yaml:"version_default,omitempty" json:"-"`
	Key            string            `yaml:"key" json:"key"`
	Label          Labels            `yaml:"label" json:"label"`
	Type           string            `yaml:"type" json:"type"`
	Options        []string          `yaml:"options" json:"options,omitempty"`
	Default        string            `yaml:"default" json:"default,omitempty"`
	Required       bool              `yaml:"required" json:"required,omitempty"`
	Pattern        string            `yaml:"pattern" json:"pattern,omitempty"`
	Hint           Labels            `yaml:"hint" json:"hint,omitempty"`
	Choices        string            `yaml:"choices" json:"choices,omitempty"`
	Suggest        string            `yaml:"suggest" json:"suggest,omitempty"`
	Display        map[string]Labels `yaml:"display" json:"display,omitempty"`
}

type ActionSchema struct {
	ID               string            `yaml:"id" json:"id"`
	Label            Labels            `yaml:"label" json:"label"`
	Fields           []FieldSchema     `yaml:"fields" json:"fields,omitempty"`
	Destructive      bool              `yaml:"destructive" json:"destructive,omitempty"`
	When             map[string]string `yaml:"when" json:"when,omitempty"`
	Resource         string            `yaml:"resource" json:"resource,omitempty"`
	RetryField       string            `yaml:"retryfield" json:"retry_field,omitempty"`
	TargetCapability string            `yaml:"targetcapability" json:"target_capability,omitempty"`
}

type InventorySchema struct {
	Key     string            `yaml:"key" json:"key,omitempty"`
	Label   Labels            `yaml:"label" json:"label,omitempty"`
	Views   []InventorySchema `yaml:"views" json:"views,omitempty"`
	Columns []FieldSchema     `yaml:"columns" json:"columns"`
	Actions []string          `yaml:"actions" json:"actions"`
	Create  []string          `yaml:"create" json:"create"`
}

type WebDriverSchema struct {
	TemplatePackage string              `yaml:"template_package" json:"template_package,omitempty"`
	FeatureFiles    map[string][]string `yaml:"feature_files" json:"-"`
	RulesDir        string              `yaml:"rules_dir" json:"-"`
	Syntax          string              `yaml:"syntax" json:"syntax"`
	ConfigDir       string              `yaml:"config_dir" json:"config_dir"`
	EnabledDir      string              `yaml:"enabled_dir" json:"enabled_dir,omitempty"`
	CustomDir       string              `yaml:"custom_dir" json:"custom_dir"`
	LogDir          string              `yaml:"log_dir" json:"log_dir"`
	FilePattern     string              `yaml:"file_pattern" json:"file_pattern"`
	Template        string              `yaml:"template" json:"template"`
	TestAction      string              `yaml:"test_action" json:"test_action"`
	ReloadAction    string              `yaml:"reload_action" json:"reload_action"`
	Features        []string            `yaml:"features" json:"features"`
}

type MountSpec struct {
	Host        string `yaml:"host" json:"host"`
	Container   string `yaml:"container,omitempty" json:"container,omitempty"`
	Description Labels `yaml:"description,omitempty" json:"description,omitempty"`
}

type WorkbenchTuneField struct {
	Key          string `yaml:"key" json:"key"`
	Label        string `yaml:"label,omitempty" json:"label,omitempty"`
	Section      string `yaml:"section,omitempty" json:"section,omitempty"`
	Directive    string `yaml:"directive,omitempty" json:"directive,omitempty"`
	Format       string `yaml:"format,omitempty" json:"format,omitempty"`
	Unit         string `yaml:"unit,omitempty" json:"unit,omitempty"`
	Hint         string `yaml:"hint,omitempty" json:"hint,omitempty"`
	DefaultValue string `yaml:"default_value,omitempty" json:"default_value,omitempty"`
	Target       string `yaml:"target,omitempty" json:"target,omitempty"`
}

type WorkbenchSpec struct {
	ServiceUnits             []string             `yaml:"service_units,omitempty" json:"service_units,omitempty"`
	ProcessNames             []string             `yaml:"process_names,omitempty" json:"process_names,omitempty"`
	ConfigPath               string               `yaml:"config_path,omitempty" json:"config_path,omitempty"`
	ConfigFallbacks          []string             `yaml:"config_fallbacks,omitempty" json:"config_fallbacks,omitempty"`
	SecondaryConfigPath      string               `yaml:"secondary_config_path,omitempty" json:"secondary_config_path,omitempty"`
	SecondaryConfigFallbacks []string             `yaml:"secondary_config_fallbacks,omitempty" json:"secondary_config_fallbacks,omitempty"`
	SecondaryLabel           string               `yaml:"secondary_label,omitempty" json:"secondary_label,omitempty"`
	LogPath                  string               `yaml:"log_path,omitempty" json:"log_path,omitempty"`
	LogFallbacks             []string             `yaml:"log_fallbacks,omitempty" json:"log_fallbacks,omitempty"`
	TuneFields               []WorkbenchTuneField `yaml:"tune_fields,omitempty" json:"tune_fields,omitempty"`
}

type PackageManifest struct {
	Workbench      *WorkbenchSpec `yaml:"workbench,omitempty" json:"workbench,omitempty"`
	DefaultVersion string         `yaml:"-" json:"default_version,omitempty"`
	Releases       []Release      `yaml:"-" json:"-"`
	SchemaVersion  int            `yaml:"schema_version" json:"schema_version"`
	Compatibility  Compatibility  `yaml:"compatibility" json:"compatibility"`
	Lifecycle      Lifecycle      `yaml:"lifecycle" json:"lifecycle"`
	Requires       []string       `yaml:"requires,omitempty" json:"requires,omitempty"`
	Conflicts      []string       `yaml:"conflicts,omitempty" json:"conflicts,omitempty"`

	AppID        string            `yaml:"-" json:"app_id"`
	Deployment   string            `yaml:"deployment" json:"deployment"`
	Alternatives []Alternative     `yaml:"alternatives,omitempty" json:"-"`
	ID           string            `yaml:"id" json:"id"`
	Name         string            `yaml:"name" json:"name"`
	Group        string            `yaml:"group" json:"group"`
	Kind         string            `yaml:"kind" json:"kind"`
	Version      string            `yaml:"version" json:"version"`
	Homepage     string            `yaml:"homepage,omitempty" json:"homepage,omitempty"`
	Versions     []string          `yaml:"versions,omitempty" json:"versions,omitempty"`
	Mounts       []MountSpec       `yaml:"mounts,omitempty" json:"mounts,omitempty"`
	Description  Labels            `yaml:"description" json:"description"`
	Capabilities []string          `yaml:"capabilities" json:"capabilities"`
	Driver       *WebDriverSchema  `yaml:"driver" json:"driver,omitempty"`
	Tools        []string          `yaml:"tools" json:"tools,omitempty"`
	Actions      []ActionSchema    `yaml:"actions" json:"actions"`
	Inventory    *InventorySchema  `yaml:"inventory" json:"inventory,omitempty"`
	Messages     map[string]Labels `yaml:"messages" json:"messages,omitempty"`
}

// Alternate deployments share only product identity, classification and
// capabilities. Actions, mounts and drivers must never leak between modes.
type Alternative struct {
	Workbench     *WorkbenchSpec `yaml:"workbench,omitempty" json:"workbench,omitempty"`
	Compatibility Compatibility  `yaml:"compatibility" json:"compatibility"`
	Lifecycle     Lifecycle      `yaml:"lifecycle" json:"lifecycle"`
	Requires      []string       `yaml:"requires,omitempty" json:"requires,omitempty"`
	Conflicts     []string       `yaml:"conflicts,omitempty" json:"conflicts,omitempty"`

	Deployment  string            `yaml:"deployment"`
	Description Labels            `yaml:"description"`
	Actions     []ActionSchema    `yaml:"actions"`
	Inventory   *InventorySchema  `yaml:"inventory,omitempty"`
	Driver      *WebDriverSchema  `yaml:"driver,omitempty"`
	Mounts      []MountSpec       `yaml:"mounts,omitempty"`
	Tools       []string          `yaml:"tools,omitempty"`
	Messages    map[string]Labels `yaml:"messages,omitempty"`
}

func (m PackageManifest) Targets() []PackageManifest {
	targets := []PackageManifest{m}
	targets[0].Alternatives = nil
	for _, a := range m.Alternatives {
		targets = append(targets, PackageManifest{
			SchemaVersion: m.SchemaVersion, Compatibility: a.Compatibility, Lifecycle: a.Lifecycle, Requires: a.Requires, Conflicts: a.Conflicts,
			ID: m.ID + "-" + a.Deployment, AppID: m.ID, Deployment: a.Deployment, Name: m.Name, Group: m.Group, Kind: m.Kind,
			Version: m.Version, Homepage: m.Homepage, Capabilities: m.Capabilities,
			Description: a.Description, Actions: a.Actions, Inventory: a.Inventory, Driver: a.Driver, Workbench: a.Workbench,
			Mounts: a.Mounts, Tools: a.Tools, Messages: a.Messages,
		})
	}
	return targets
}

type Compatibility struct {
	MinPanel      string   `yaml:"min_panel" json:"min_panel"`
	MaxPanel      string   `yaml:"max_panel,omitempty" json:"max_panel,omitempty"`
	OS            []string `yaml:"os" json:"os"`
	Architectures []string `yaml:"architectures" json:"architectures"`
	Distributions []string `yaml:"distributions,omitempty" json:"distributions,omitempty"`
}

type Lifecycle struct {
	Verification string `yaml:"verify" json:"verify"`
	Rollback     string `yaml:"rollback" json:"rollback"`
}
