//! Discover products, load their manifests and validate the dependency graph.
mod contracts;
use crate::{releases, schema::Manifest, tree};
use anyhow::{Context, Result, ensure};
use contracts::{check_manifest, validate_tuning};
use regex::Regex;
use semver::Version;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
    sync::LazyLock,
};

static FIELD: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[a-z][a-z0-9_]{0,35}$").unwrap());

pub fn panel_version(s: &str) -> Result<Version> {
    let raw = s.strip_prefix('v').unwrap_or(s);
    let normalized = match raw.bytes().filter(|&c| c == b'.').count() {
        0 if raw.bytes().all(|b| b.is_ascii_digit()) => format!("{raw}.0.0"),
        1 if releases::numeric(raw) => format!("{raw}.0"),
        _ => raw.to_owned(),
    };
    Version::parse(&normalized).with_context(|| format!("invalid panel version {s}"))
}

pub fn validate(root: &Path, panel: Option<&Version>) -> Result<usize> {
    tree::validate(root)?;
    validate_compose(root)?;
    let mut products = Vec::new();
    for entry in fs::read_dir(root)? {
        let entry = entry?;
        if !entry.file_type()?.is_dir() || entry.file_name() == "shared" {
            continue;
        }
        let path = entry.path();
        products.push(read_product(&path, panel).with_context(|| path.display().to_string())?);
    }
    ensure!(!products.is_empty(), "empty catalog");
    validate_graph(&products)?;
    check_tuning_files(root, &products)?;
    Ok(products.len())
}

fn validate_compose(root: &Path) -> Result<()> {
    #[derive(serde::Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Translation {
        name: Option<String>,
        description: String,
    }
    #[derive(serde::Deserialize)]
    #[serde(deny_unknown_fields)]
    struct Template {
        id: String,
        name: String,
        category: String,
        description: String,
        #[serde(default)]
        translations: BTreeMap<String, Translation>,
        yaml: String,
    }
    let templates: Vec<Template> = tree::yaml(&root.join("shared/compose.yml"))?;
    let mut ids = BTreeSet::new();
    for t in templates {
        ensure!(
            tree::NAME.is_match(&t.id)
                && ids.insert(t.id.clone())
                && !t.name.trim().is_empty()
                && !t.category.is_empty()
                && !t.description.trim().is_empty()
                && t.yaml.len() <= 256 * 1024,
            "invalid or repeated Compose template {}",
            t.id
        );
        ensure!(
            t.translations
                .get("zh-CN")
                .is_some_and(|text| !text.description.trim().is_empty()),
            "{}: missing Simplified Chinese Compose translation",
            t.id
        );
        for (locale, text) in &t.translations {
            ensure!(
                tree::valid_locale(locale)
                    && text
                        .name
                        .as_ref()
                        .is_none_or(|name| !name.trim().is_empty())
                    && !text.description.trim().is_empty(),
                "{}: invalid Compose translation for {locale}",
                t.id
            );
        }
        let data: yaml_serde::Value = yaml_serde::from_str(&t.yaml)?;
        ensure!(
            data["services"].as_mapping().is_some_and(|m| !m.is_empty()),
            "{}: missing services",
            t.id
        );
    }
    Ok(())
}

fn read_product(dir: &Path, panel: Option<&Version>) -> Result<Manifest> {
    for file in ["run.sh", "README.md", "README_zh.md"] {
        tree::require_file(&dir.join(file))?;
    }
    tree::logo(dir)?;
    let manifest: Manifest = tree::yaml(&dir.join("data.yml"))?;
    let id = &manifest.id;
    ensure!(
        manifest.homepage.is_empty()
            || manifest
                .homepage
                .strip_prefix("https://")
                .or_else(|| manifest.homepage.strip_prefix("http://"))
                .is_some_and(|url| !url.starts_with('/')
                    && !url.is_empty()
                    && !url.contains(char::is_whitespace)),
        "invalid application homepage"
    );
    ensure!(
        manifest.schema_version == 1
            && dir.file_name().and_then(|s| s.to_str()) == Some(id.as_str())
            && tree::NAME.is_match(id)
            && id.len() <= 64
            && !manifest.name.trim().is_empty(),
        "expected schema v1 with matching application ID and name"
    );
    ensure!(
        releases::numeric(&manifest.version) && !manifest.group.trim().is_empty(),
        "invalid version or group"
    );
    ensure!(
        manifest.kind == "container" && manifest.deployment == "container",
        "expected kind and deployment to be container"
    );
    check_manifest(&manifest, panel)?;
    releases::validate(dir, &manifest)?;
    Ok(manifest)
}

fn check_tuning_files(root: &Path, products: &[Manifest]) -> Result<()> {
    let dir = root.join("shared/tuning");
    let mut used = BTreeSet::new();
    for wb in products.iter().filter_map(|m| m.workbench.as_ref()) {
        if wb.tuning.is_empty() {
            continue;
        }
        ensure!(tree::NAME.is_match(&wb.tuning), "invalid tuning form name");
        let path = dir.join(format!("{}.yml", wb.tuning));
        validate_tuning(&path, wb).with_context(|| format!("tuning form {}", wb.tuning))?;
        used.insert(path);
    }
    if dir.try_exists()? {
        for file in fs::read_dir(dir)? {
            let path = file?.path();
            ensure!(
                used.contains(&path),
                "unreferenced tuning form {}",
                path.display()
            );
        }
    }
    Ok(())
}

fn validate_graph(products: &[Manifest]) -> Result<()> {
    let mut targets = BTreeMap::new();
    for product in products {
        let id = product.id.clone();
        ensure!(
            targets.insert(id.clone(), product).is_none(),
            "duplicate application {id}"
        );
    }
    for (id, target) in &targets {
        for other in &target.conflicts {
            ensure!(
                other != id && targets.get(other).is_some_and(|t| t.conflicts.contains(id)),
                "{id}: missing or asymmetric conflict with {other}"
            );
        }
        // A walk from every root detects both dependency cycles and transitive conflicts.
        let mut required = BTreeSet::new();
        let mut pending = vec![id];
        while let Some(next) = pending.pop() {
            // The panel checks the Docker Engine on the host before enqueueing.
            if next == "docker" && !targets.contains_key(next) {
                continue;
            }
            if !required.insert(next) {
                continue;
            }
            let entry = targets
                .get(next)
                .with_context(|| format!("{id}: missing dependency {next}"))?;
            for conflict in &entry.conflicts {
                ensure!(
                    !required.contains(conflict),
                    "{id}: requires conflicting targets {next} and {conflict}"
                );
            }
            ensure!(!entry.requires.contains(id), "{id}: dependency cycle");
            pending.extend(entry.requires.iter());
        }
    }
    Ok(())
}
