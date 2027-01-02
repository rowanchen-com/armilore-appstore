//! Typed application and release metadata for the catalog validator.

use serde::Deserialize;
use std::collections::BTreeMap;

pub type Labels = BTreeMap<String, String>;

pub const INSTANCE: &str = "${ARMILORE_ROOT}/docker/apps/${ARMILORE_INSTANCE_NAME}";
pub const SOCKET_DIR: &str = "${ARMILORE_ROOT}/docker/run/php/${ARMILORE_INSTANCE_NAME}";

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Manifest {
    pub schema_version: u32,
    pub id: String,
    pub name: String,
    pub group: String,
    pub kind: String,
    pub version: String,
    #[serde(default)]
    pub homepage: String,
    pub capabilities: Vec<String>,
    pub deployment: String,
    pub compatibility: Compatibility,
    pub lifecycle: Lifecycle,
    pub description: Labels,
    pub actions: Vec<Action>,
    #[serde(default)]
    pub requires: Vec<String>,
    #[serde(default)]
    pub conflicts: Vec<String>,
    #[serde(default)]
    pub mounts: Vec<Mount>,
    pub inventory: Option<SqlInventory>,
    pub workbench: Option<Workbench>,
}

impl Manifest {
    pub fn has(&self, capability: &str) -> bool {
        self.capabilities.iter().any(|name| name == capability)
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Compatibility {
    pub min_panel: String,
    pub max_panel: Option<String>,
    pub architectures: Vec<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Lifecycle {
    pub verify: String,
    pub rollback: String,
    #[serde(default)]
    pub upgrade_scope: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Action {
    pub id: String,
    pub label: Labels,
    #[serde(default)]
    pub fields: Vec<Field>,
    #[serde(default)]
    pub destructive: bool,
    pub resource: Option<String>,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Field {
    pub key: String,
    pub label: Labels,
    pub r#type: String,
    pub options: Option<Vec<String>>,
    pub default: String,
    pub install_only: bool,
    pub required: bool,
    pub advanced: bool,
    pub pattern: String,
    pub hint: Labels,
    pub choices: String,
    pub display: BTreeMap<String, Labels>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SqlInventory {
    pub client: String,
    pub diagnostics: String,
    #[serde(default)]
    pub sql_import: bool,
    #[serde(default)]
    pub sql_copy: bool,
    pub columns: Vec<InventoryColumn>,
    pub account_columns: Vec<InventoryColumn>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct InventoryColumn {
    pub key: String,
    pub label: Labels,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Mount {
    pub host: String,
    pub container: String,
    pub description: Labels,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Workbench {
    pub extensions: Option<Extensions>,
    pub fastcgi_socket: String,
    pub config_check: String,
    pub tuning: String,
    pub config_path: String,
    pub secondary_config_path: String,
    pub global_config_path: String,
    pub secondary_label: String,
    pub log_path: String,
    pub slow_log_path: String,
    pub tune_fields: Vec<TuneField>,
    pub tune_overrides: Vec<TuneOverride>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Extensions {
    pub core: Vec<String>,
    pub optional: Vec<OptionalExtension>,
    pub presets: Vec<ExtensionPreset>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct OptionalExtension {
    pub name: String,
    pub category: String,
    pub pie: Option<String>,
    pub supported_versions: Vec<String>,
    pub description: Labels,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ExtensionPreset {
    pub id: String,
    pub label: Labels,
    pub extensions: Vec<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct TuneOverride {
    pub path: String,
    #[serde(default)]
    pub section: String,
    pub fields: BTreeMap<String, String>,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct TuneField {
    pub key: String,
    pub label: String,
    pub section: String,
    pub directive: String,
    pub format: String,
    pub unit: String,
    pub hint: String,
    pub default_value: String,
    pub target: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Release {
    pub version: String,
    pub files: Vec<String>,
    pub image: String,
}
