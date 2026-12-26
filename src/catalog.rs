use crate::{
    releases::{self, Releases},
    schema::{Action, Inventory, Labels, Manifest, Target},
    tree,
};
use anyhow::{Context, Result, ensure};
use regex::Regex;
use semver::Version;
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
    sync::LazyLock,
};

static FIELD: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[a-z][a-z0-9_]{0,35}$").unwrap());

pub struct Product {
    pub id: String,
    pub releases: Releases,
    pub targets: Vec<Target>,
}

pub fn panel_version(s: &str) -> Result<Version> {
    let raw = s.strip_prefix('v').unwrap_or(s);
    let normalized = match raw.bytes().filter(|&c| c == b'.').count() {
        0 if raw.bytes().all(|b| b.is_ascii_digit()) => format!("{raw}.0.0"),
        1 if releases::numeric(raw) => format!("{raw}.0"),
        _ => raw.to_owned(),
    };
    Version::parse(&normalized).with_context(|| format!("invalid panel version {s}"))
}

pub fn validate(root: &Path, panel: Option<&Version>) -> Result<Vec<Product>> {
    tree::validate(root)?;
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
    products.sort_by(|a, b| a.id.cmp(&b.id));
    validate_graph(&products)?;
    Ok(products)
}

fn read_product(dir: &Path, panel: Option<&Version>) -> Result<Product> {
    for file in ["run.sh", "README.md", "README_en.md"] {
        tree::require_file(&dir.join(file))?;
    }
    tree::logo(dir)?;
    let manifest: Manifest = tree::yaml(&dir.join("data.yml"))?;
    let id = manifest.id;
    ensure!(
        manifest.schema_version == 1
            && dir.file_name().and_then(|s| s.to_str()) == Some(id.as_str())
            && tree::NAME.is_match(&id)
            && id.len() <= 64
            && !manifest.name.trim().is_empty(),
        "expected schema v1 with matching application ID and name"
    );
    ensure!(
        releases::numeric(&manifest.version)
            && !manifest.group.trim().is_empty()
            && matches!(manifest.kind.as_str(), "native" | "runtime" | "container"),
        "invalid version, group or kind"
    );

    let primary: Target = yaml_serde::from_value(yaml_serde::Value::Mapping(manifest.primary))?;
    let releases = Releases::read(dir, &id, &primary.deployment)?;
    let mut targets = vec![primary];
    targets.extend(manifest.alternatives);
    let mut modes = BTreeSet::new();
    let script = fs::read_to_string(dir.join("run.sh"))?;
    for (index, target) in targets.iter().enumerate() {
        let mode = target.deployment.as_str();
        ensure!(
            matches!(mode, "standalone" | "system" | "container") && modes.insert(mode),
            "invalid or repeated deployment {mode}"
        );
        if targets.len() > 1 {
            let reference = format!("./scripts/{mode}.sh");
            ensure!(
                script.contains(&reference),
                "missing dispatch to {reference}"
            );
            tree::require_file(&dir.join(reference))?;
        }
        let default = if index == 0 {
            releases.default.as_str()
        } else {
            ""
        };
        check_target(target, dir, default, panel).with_context(|| format!("deployment {mode}"))?;
    }
    Ok(Product {
        id,
        releases,
        targets,
    })
}

fn unique(list: &[String], allowed: &[&str]) -> bool {
    let mut seen = BTreeSet::new();
    list.iter().all(|s| {
        tree::NAME.is_match(s)
            && seen.insert(s)
            && (allowed.is_empty() || allowed.contains(&s.as_str()))
    })
}

fn localized(labels: &Labels) -> bool {
    ["zh-CN", "zh-TW", "en"]
        .iter()
        .all(|lang| labels.get(*lang).is_some_and(|s| !s.trim().is_empty()))
}

fn check_target(target: &Target, dir: &Path, default: &str, panel: Option<&Version>) -> Result<()> {
    let c = &target.compatibility;
    let min = panel_version(&c.min_panel)?;
    let max = c
        .max_panel
        .as_deref()
        .filter(|v| !v.is_empty())
        .map(panel_version)
        .transpose()?;
    ensure!(
        max.as_ref().is_none_or(|v| min.cmp_precedence(v).is_lt()),
        "invalid panel version range"
    );
    if let Some(v) = panel {
        ensure!(
            !v.cmp_precedence(&min).is_lt()
                && max.as_ref().is_none_or(|end| v.cmp_precedence(end).is_lt()),
            "incompatible with panel {v}"
        );
    }
    ensure!(
        !c.os.is_empty()
            && unique(&c.os, &["linux"])
            && !c.architectures.is_empty()
            && unique(&c.architectures, &["amd64", "arm64"])
            && unique(&c.distributions, &[]),
        "invalid platform compatibility"
    );
    ensure!(
        unique(&target.requires, &[]) && unique(&target.conflicts, &[]),
        "invalid dependency list"
    );
    ensure!(
        localized(&target.description),
        "incomplete localized description"
    );
    let mut ids = BTreeSet::new();
    for action in &target.actions {
        ensure!(
            tree::NAME.is_match(&action.id) && ids.insert(action.id.as_str()),
            "invalid or duplicate action {}",
            action.id
        );
        check_action(action, default).with_context(|| format!("action {}", action.id))?;
    }
    let lifecycle = &target.lifecycle;
    ensure!(
        matches!(lifecycle.verify.as_str(), "installed" | "running")
            && matches!(lifecycle.upgrade_scope.as_str(), "" | "major" | "series")
            && (lifecycle.upgrade_scope.is_empty() || target.deployment == "standalone")
            && matches!(
                lifecycle.rollback.as_str(),
                "automatic" | "automatic_and_manual" | "none"
            )
            && ids.contains("install")
            && (ids.contains("rollback") == (lifecycle.rollback == "automatic_and_manual")),
        "invalid lifecycle or missing corresponding action"
    );
    if let Some(inventory) = &target.inventory {
        check_inventory(inventory, &ids)?;
    }
    if let Some(driver) = &target.driver {
        ensure!(
            tree::TEMPLATE.is_match(&driver.template)
                && driver.template_package.is_empty()
                && ids.contains(driver.test_action.as_str())
                && ids.contains(driver.reload_action.as_str()),
            "invalid driver template or actions"
        );
        tree::require_file(&dir.join(&driver.template))?;
    }
    if let Some(wb) = &target.workbench {
        let mut keys = BTreeSet::new();
        for f in &wb.tune_fields {
            ensure!(
                FIELD.is_match(&f.key)
                    && keys.insert(&f.key)
                    && matches!(
                        f.format.as_str(),
                        "nginx"
                            | "php_ini"
                            | "ini"
                            | "section_ini"
                            | "postgres"
                            | "postgresql"
                            | "directive"
                    )
                    && matches!(f.target.as_str(), "" | "primary" | "secondary")
                    && (f.target != "secondary" || !wb.secondary_config_path.is_empty()),
                "invalid tuning field {}",
                f.key
            );
        }
    }
    Ok(())
}

fn check_inventory(view: &Inventory, actions: &BTreeSet<&str>) -> Result<()> {
    ensure!(!view.columns.is_empty(), "missing inventory columns");
    for id in view.actions.iter().chain(&view.create) {
        ensure!(
            actions.contains(id.as_str()),
            "unknown inventory action {id}"
        );
    }
    for child in &view.views {
        check_inventory(child, actions)?;
    }
    Ok(())
}

fn check_action(action: &Action, default: &str) -> Result<()> {
    ensure!(localized(&action.label), "missing localized action label");
    if matches!(
        action.id.as_str(),
        "upgrade" | "rollback" | "uninstall" | "drop" | "restore" | "stop" | "restart"
    ) {
        ensure!(action.destructive, "confirmation required");
    }
    let mut keys = BTreeSet::new();
    let resource = action.resource.as_deref().unwrap_or_default();
    for f in &action.fields {
        ensure!(
            FIELD.is_match(&f.key) && keys.insert(f.key.as_str()),
            "invalid or repeated field {}",
            f.key
        );
        ensure!(
            matches!(
                f.r#type.as_str(),
                "text" | "password" | "multiple" | "select" | "directory"
            ),
            "invalid field type {}",
            f.r#type
        );
        let catalog = f.choices == "catalog/versions";
        if catalog {
            ensure!(
                f.options.is_none()
                    && f.pattern.is_empty()
                    && f.default.is_empty()
                    && !default.is_empty()
                    && !f.version_default,
                "{}: conflicting version choices",
                f.key
            );
        }
        if f.version_default {
            ensure!(
                !default.is_empty() && f.default.is_empty(),
                "{}: invalid version_default",
                f.key
            );
        }
        if resource == "version" && f.key == "version" && !default.is_empty() {
            ensure!(
                f.pattern.is_empty() && (action.id != "install" || catalog),
                "use catalog/versions for installation"
            );
        }
        let options = f.options.as_deref().unwrap_or_default();
        let value = if f.version_default || catalog {
            default
        } else {
            f.default.as_str()
        };
        if f.r#type == "password" {
            ensure!(
                value.is_empty() && options.is_empty() && f.choices.is_empty() && resource != f.key,
                "{}: invalid password field",
                f.key
            );
        }
        if f.r#type == "select" {
            ensure!(
                !options.is_empty() || !f.choices.is_empty(),
                "{}: missing options",
                f.key
            );
        }
        if !f.pattern.is_empty() {
            let re = Regex::new(&format!(r"\A(?:{})\z", f.pattern))
                .with_context(|| format!("invalid pattern for {}", f.key))?;
            ensure!(
                value.is_empty() || re.is_match(value),
                "{}: default fails pattern",
                f.key
            );
        }
        ensure!(
            value.is_empty() || options.is_empty() || options.iter().any(|v| v == value),
            "{}: default missing from options",
            f.key
        );
    }
    for key in [resource, action.retryfield.as_deref().unwrap_or_default()] {
        ensure!(
            key.is_empty() || keys.contains(key),
            "unknown field reference {key}"
        );
    }
    Ok(())
}

fn validate_graph(products: &[Product]) -> Result<()> {
    let mut targets = BTreeMap::new();
    for product in products {
        for (index, target) in product.targets.iter().enumerate() {
            let id = if index == 0 {
                product.id.clone()
            } else {
                format!("{}-{}", product.id, target.deployment)
            };
            ensure!(
                targets.insert(id.clone(), target).is_none(),
                "duplicate target {id}"
            );
        }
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
