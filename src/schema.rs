//! Strict schema v1. Fields consumed only by the panel still need type checking here.
#![allow(dead_code)]

use serde::Deserialize;
use std::collections::BTreeMap;

pub type Labels = BTreeMap<String, String>;

#[derive(Deserialize)]
pub struct Manifest {
    pub schema_version: u32,
    pub id: String,
    pub name: String,
    pub group: String,
    pub kind: String,
    pub version: String,
    #[serde(default)]
    pub homepage: String,
    #[serde(default)]
    pub capabilities: Vec<String>,
    #[serde(default)]
    pub alternatives: Vec<Target>,
    // Read the remaining root keys as a Target with the same strict rules as alternatives.
    #[serde(flatten)]
    pub primary: yaml_serde::Mapping,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Target {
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
    pub tools: Vec<String>,
    #[serde(default)]
    pub mounts: Vec<Mount>,
    #[serde(default)]
    pub messages: BTreeMap<String, Labels>,
    pub inventory: Option<Inventory>,
    pub driver: Option<Driver>,
    pub workbench: Option<Workbench>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Compatibility {
    pub min_panel: String,
    pub max_panel: Option<String>,
    pub os: Vec<String>,
    pub architectures: Vec<String>,
    #[serde(default)]
    pub distributions: Vec<String>,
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
    pub when: Option<BTreeMap<String, String>>,
    pub resource: Option<String>,
    pub retryfield: Option<String>,
    pub targetcapability: Option<String>,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Field {
    pub key: String,
    pub label: Labels,
    pub r#type: String,
    pub options: Option<Vec<String>>,
    pub default: String,
    pub version_default: bool,
    pub required: bool,
    pub pattern: String,
    pub hint: Labels,
    pub choices: String,
    pub suggest: String,
    pub display: BTreeMap<String, Labels>,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Inventory {
    pub key: String,
    pub label: Labels,
    pub views: Vec<Inventory>,
    pub columns: Vec<Field>,
    pub actions: Vec<String>,
    pub create: Vec<String>,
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
pub struct Driver {
    pub template_package: String,
    pub feature_files: BTreeMap<String, Vec<String>>,
    pub rules_dir: String,
    pub syntax: String,
    pub config_dir: String,
    pub enabled_dir: String,
    pub custom_dir: String,
    pub log_dir: String,
    pub file_pattern: String,
    pub template: String,
    pub test_action: String,
    pub reload_action: String,
    pub features: Vec<String>,
}

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Workbench {
    pub service_units: Vec<String>,
    pub process_names: Vec<String>,
    pub config_path: String,
    pub config_fallbacks: Vec<String>,
    pub secondary_config_path: String,
    pub secondary_config_fallbacks: Vec<String>,
    pub secondary_label: String,
    pub log_path: String,
    pub log_fallbacks: Vec<String>,
    pub tune_fields: Vec<TuneField>,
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

#[derive(Deserialize, Default)]
#[serde(default, deny_unknown_fields)]
pub struct Release {
    pub version: String,
    pub default: bool,
    pub release_tag: String,
    pub source_sha256: String,
    pub files: Vec<String>,
    pub branch: String,
    pub socket: String,
    pub service: String,
    pub image: String,
    pub default_port: u16,
    pub default_bind: String,
    pub mounts: Vec<String>,
}
