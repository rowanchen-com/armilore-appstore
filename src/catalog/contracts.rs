//! Application deployment and form contracts.
use super::{FIELD, panel_version};
use crate::{
    schema::{Action, InventoryColumn, Labels, Manifest, Platform},
    tree,
};
use anyhow::{Context, Result, ensure};
use regex::Regex;
use semver::Version;
use std::{collections::BTreeSet, path::Path};

pub(super) fn validate_tuning(path: &Path, wb: &crate::schema::Workbench) -> Result<()> {
    use serde_json::Value;
    let doc: Value = tree::yaml(path)?;
    let localized_value = |value: &Value| {
        let Some(labels) = value.as_object() else {
            return false;
        };
        ["en", "zh-CN"].iter().all(|lang| {
            labels
                .get(*lang)
                .and_then(Value::as_str)
                .is_some_and(|text| !text.trim().is_empty())
        }) && labels.iter().all(|(tag, text)| {
            tree::valid_locale(tag) && text.as_str().is_some_and(|value| !value.trim().is_empty())
        })
    };
    let keys: BTreeSet<_> = wb.tune_fields.iter().map(|f| f.key.as_str()).collect();
    let mut groups = BTreeSet::new();
    let mut fields = BTreeSet::new();
    for group in doc["groups"].as_array().context("missing groups")? {
        let id = group["id"].as_str().context("missing group id")?;
        ensure!(
            tree::NAME.is_match(id) && groups.insert(id) && localized_value(&group["label"]),
            "invalid group {id}"
        );
        for field in group["fields"].as_array().context("missing fields")? {
            let key = field["key"].as_str().context("missing field key")?;
            let kind = field["type"].as_str().unwrap_or("text");
            ensure!(
                keys.contains(key)
                    && fields.insert(key)
                    && localized_value(&field["label"])
                    && matches!(kind, "text" | "select" | "password" | "textarea"),
                "undeclared, repeated or invalid field {key}"
            );
            if kind == "select" {
                let opts = field["options"].as_array().context("missing options")?;
                let mut seen = BTreeSet::new();
                ensure!(
                    !opts.is_empty()
                        && opts.iter().all(|o| o["value"]
                            .as_str()
                            .is_some_and(|v| seen.insert(v.to_owned()))
                            && localized_value(&o["label"])),
                    "invalid options for {key}"
                );
            }
        }
    }
    let Some(preset) = doc.get("preset") else {
        return Ok(());
    };
    let valid = |key: &str| keys.contains(key) || key.starts_with('_');
    for row in std::iter::once(preset)
        .chain(preset["tiers"].as_array().into_iter().flatten())
        .chain(preset["scenarios"].as_array().into_iter().flatten())
    {
        if let Some(label) = row.get("label") {
            ensure!(localized_value(label), "invalid preset label");
        }
        for (k, v) in row["values"].as_object().context("missing preset values")? {
            ensure!(valid(k) && v.is_string(), "invalid preset value {k}");
        }
    }
    for rule in preset["scale"].as_array().into_iter().flatten() {
        let key = rule["key"].as_str().context("missing scaling target")?;
        ensure!(
            valid(key)
                && rule["step"].as_f64().is_none_or(|v| v > 0.0)
                && rule["divide"].as_f64().is_none_or(|v| v > 0.0),
            "invalid scaling rule {key}"
        );
    }
    Ok(())
}

fn unique(list: &[String], allowed: &[&str]) -> bool {
    let mut seen = BTreeSet::new();
    list.iter().all(|s| {
        tree::NAME.is_match(s)
            && seen.insert(s)
            && (allowed.is_empty() || allowed.contains(&s.as_str()))
    })
}

fn supported_series(id: &str) -> &'static [&'static str] {
    match id {
        "debian" => &["12", "13"],
        "ubuntu" => &["22.04", "24.04", "26.04"],
        "rocky" | "almalinux" => &["9", "10"],
        "opencloudos" => &["9"],
        _ => &[],
    }
}

fn valid_platforms(platforms: &[Platform], architectures: &[String]) -> bool {
    let mut seen = BTreeSet::new();
    platforms.iter().all(|p| {
        seen.insert(p)
            && supported_series(&p.id).contains(&p.series.as_str())
            && (p.arch.is_empty() || architectures.contains(&p.arch))
            && (p.min_version.is_empty()
                || p.min_version
                    .strip_prefix(p.series.as_str())
                    .and_then(|s| s.strip_prefix('.'))
                    .is_some_and(|s| {
                        s.split('.')
                            .all(|v| !v.is_empty() && v.bytes().all(|b| b.is_ascii_digit()))
                    }))
    })
}

pub(super) fn localized(labels: &Labels) -> bool {
    // English and Simplified Chinese are required. Other valid locales are optional.
    ["en", "zh-CN"].iter().all(|lang| {
        labels
            .get(*lang)
            .is_some_and(|text| !text.trim().is_empty())
    }) && labels
        .iter()
        .all(|(tag, text)| tree::valid_locale(tag) && !text.trim().is_empty())
}

fn valid_unit(unit: &str) -> bool {
    let name = unit.replace("${VERSION}", "1");
    !name.is_empty()
        && name.len() <= 200
        && !name.starts_with('-')
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b"._-@".contains(&b))
}

fn valid_path(value: &str) -> bool {
    (value.starts_with('/') || value.starts_with("${ARMILORE_ROOT}/"))
        && !value.contains(['\0', '\n', '\r', '\\'])
        && !value
            .split('/')
            .skip(1)
            .any(|part| matches!(part, "" | "." | ".."))
}

pub(super) fn check_manifest(target: &Manifest, panel: Option<&Version>) -> Result<()> {
    let package = &target.id;
    let capabilities = &target.capabilities;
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
        !c.architectures.is_empty()
            && unique(&c.architectures, &["amd64", "arm64"])
            && valid_platforms(&c.platforms, &c.architectures),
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
    for mount in &target.mounts {
        ensure!(
            valid_path(&mount.host)
                && (mount.container.is_empty()
                    || (mount.container.starts_with('/') && valid_path(&mount.container)))
                && localized(&mount.description),
            "invalid mount {}",
            mount.host
        );
    }
    let mut ids = BTreeSet::new();
    let versioned = target
        .actions
        .iter()
        .any(|a| a.id == "install" && a.resource.as_deref() == Some("version"));
    for action in &target.actions {
        ensure!(
            tree::NAME.is_match(&action.id) && ids.insert(action.id.as_str()),
            "invalid or duplicate action {}",
            action.id
        );
        if action.id == "restore" {
            let sql = capabilities.iter().any(|c| c == "database.sql");
            let archive = action.fields.iter().find(|f| f.key == "archive");
            if let Some(field) = archive {
                let prefix = if sql {
                    format!("{package}-db-")
                } else {
                    format!("{package}-")
                };
                ensure!(
                    field.required
                        && field.r#type == "text"
                        && field.default.is_empty()
                        && field.pattern.starts_with(prefix.as_str()),
                    "restore needs a required archive field with a {prefix} filename pattern"
                );
            }
            if sql {
                ensure!(archive.is_some() && action.resource.as_deref()==Some("database")
                    && action.fields.iter().any(|f| f.key=="database" && f.required)
                    && action.fields.iter().any(|f| f.key=="target_mode" && f.required
                        && f.r#type=="select" && f.default=="existing"
                        && f.options.as_deref().is_some_and(|options| matches!(options, [a, b] if a == "existing" && b == "create"))),
                    "SQL restore requires archive, database and existing/create target_mode fields"
                );
            }
        }
        for field in &action.fields {
            ensure!(
                !field.install_only
                    || (target.deployment == "container"
                        && action.id == "install"
                        && field.key != "bind"),
                "{}: install_only requires a container installation parameter",
                field.key
            );
        }
        check_action(
            action,
            &target.version,
            &c.architectures,
            &target.deployment,
            versioned,
        )
        .with_context(|| format!("action {}", action.id))?;
    }
    if target.deployment == "container" && capabilities.iter().any(|cap| cap == "container.rebuild")
    {
        ensure!(
            ids.contains("rebuild") && ids.contains("rollback"),
            "container rebuilds require a rebuild and a recovery action"
        );
    }
    let lifecycle = &target.lifecycle;
    if target.deployment == "standalone" {
        let units = target
            .workbench
            .as_ref()
            .map_or(&[][..], |w| w.service_units.as_slice());
        ensure!(
            units.len() <= 32 && units.iter().all(|unit| valid_unit(unit)),
            "invalid service unit list"
        );
        if lifecycle.verify == "running"
            || ["start", "stop", "restart"]
                .iter()
                .any(|op| ids.contains(*op))
        {
            ensure!(!units.is_empty(), "missing application service units");
        }
    }
    if target.deployment == "container"
        && capabilities
            .iter()
            .any(|cap| cap == "container.upgrade_backup")
    {
        ensure!(
            lifecycle.rollback == "automatic_and_manual"
                && capabilities.iter().any(|cap| cap == "container.rebuild")
                && ids.contains("upgrade"),
            "offline backups require upgrade, rebuild and verified rollback"
        );
    }
    ensure!(
        matches!(lifecycle.verify.as_str(), "installed" | "running")
            && matches!(lifecycle.upgrade_scope.as_str(), "" | "major" | "series")
            && matches!(
                lifecycle.rollback.as_str(),
                "automatic" | "automatic_and_manual" | "none"
            )
            && ids.contains("install")
            && (ids.contains("rollback") == (lifecycle.rollback == "automatic_and_manual")),
        "invalid lifecycle or missing corresponding action"
    );
    let native_sql =
        target.deployment == "standalone" && capabilities.iter().any(|cap| cap == "database.sql");
    ensure!(
        native_sql == target.inventory.is_some(),
        "the SQL inventory belongs to a native SQL database"
    );
    if let Some(inventory) = &target.inventory {
        check_columns(&inventory.columns, "database")?;
        check_columns(&inventory.account_columns, "user")?;
        ensure!(
            matches!(inventory.diagnostics.as_str(), "" | "mysql" | "postgres"),
            "invalid SQL dialect"
        );
        ensure!(
            !inventory.sql_copy || inventory.sql_import,
            "SQL copy requires import support"
        );
        if inventory.sql_import {
            ensure!(
                !inventory.diagnostics.is_empty()
                    && target.actions.iter().any(|a| a.id == "dump"
                        && a.fields.iter().any(|f| f.key == "database" && f.required))
                    && target.actions.iter().any(|a| a.id == "restore"
                        && a.fields
                            .iter()
                            .any(|f| f.key == "archive" && f.required && !f.pattern.is_empty())),
                "SQL import requires a SQL dialect and a restorable single-database dump"
            );
        }
    }
    if capabilities
        .iter()
        .any(|cap| matches!(cap.as_str(), "web.nginx" | "web.openresty"))
    {
        ensure!(
            ids.contains("test") && ids.contains("reload"),
            "web servers require test and reload actions"
        );
        let wb = target
            .workbench
            .as_ref()
            .context("missing web server workbench")?;
        let prefix = format!("${{ARMILORE_ROOT}}/server/{package}/");
        let local = |path: &str| {
            path.strip_prefix(&prefix).is_some_and(|tail| {
                valid_path(path) && !tail.replace("${VERSION}", "1").contains('$')
            })
        };
        ensure!(
            matches!(wb.service_units.as_slice(), [unit] if valid_unit(unit))
                && wb.config_check == "test-reload"
                && local(&wb.config_path)
                && wb.config_path[prefix.len()..].contains('/')
                && local(&wb.log_path),
            "web server capability requires one service unit, test-reload and package-local config and log paths"
        );
    }
    let socket = target
        .workbench
        .as_ref()
        .map_or("", |wb| wb.fastcgi_socket.as_str());
    let fastcgi = capabilities.iter().any(|cap| cap == "runtime.fastcgi")
        && target.deployment == "standalone";
    ensure!(
        fastcgi != socket.is_empty(),
        "declare a socket for each standalone FastCGI runtime"
    );
    if fastcgi {
        ensure!(
            versioned
                && target
                    .actions
                    .iter()
                    .all(|a| a.id != "upgrade" || a.resource.as_deref() == Some("version"))
                && socket.len() <= 96
                && socket.ends_with(".sock")
                && socket.split('/').all(|s| !s.is_empty()
                    && !s.starts_with('.')
                    && s.bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))),
            "invalid FastCGI version layout or socket path"
        );
    }
    if let Some(wb) = &target.workbench {
        for primary in [&wb.config_path, &wb.secondary_config_path, &wb.log_path] {
            if primary.is_empty() {
                continue;
            }
            ensure!(valid_path(primary), "invalid workbench path {primary}");
        }
        ensure!(
            wb.secondary_label.is_empty() || !wb.secondary_config_path.is_empty(),
            "missing secondary configuration path"
        );
        let mut keys = BTreeSet::new();
        for f in &wb.tune_fields {
            ensure!(
                FIELD.is_match(&f.key)
                    && keys.insert(&f.key)
                    && [
                        &f.label,
                        &f.hint,
                        &f.unit,
                        &f.default_value,
                        &f.directive,
                        &f.section
                    ]
                    .iter()
                    .all(|s| !s.contains(['\n', '\r', '\0']))
                    && !f.directive.contains(char::is_whitespace)
                    && matches!(
                        f.format.as_str(),
                        "terminated" | "ini" | "section_ini" | "quoted" | "directive"
                    )
                    && (f.format != "section_ini" || !f.section.trim().is_empty())
                    && (f.format != "terminated" || FIELD.is_match(&f.section))
                    && matches!(f.target.as_str(), "" | "primary" | "secondary")
                    && (f.target != "secondary" || !wb.secondary_config_path.is_empty()),
                "invalid tuning field {}",
                f.key
            );
        }
        let mut paths = std::collections::BTreeSet::new();
        ensure!(
            wb.tune_overrides.len() <= 8,
            "too many tuning override files"
        );
        for layer in &wb.tune_overrides {
            ensure!(
                !layer.fields.is_empty()
                    && paths.insert(&layer.path)
                    && layer.path.split('/').all(|part| !part.is_empty()
                        && !part.starts_with('.')
                        && part
                            .bytes()
                            .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b)))
                    && !layer.section.contains(['[', ']', '\n', '\r', '\0']),
                "invalid tuning override file"
            );
            for (key, directive) in &layer.fields {
                ensure!(
                    wb.tune_fields.iter().any(
                        |f| f.key == *key && matches!(f.format.as_str(), "ini" | "section_ini")
                    ) && !directive.is_empty()
                        && directive
                            .bytes()
                            .all(|b| b.is_ascii_alphanumeric() || b"._-[]".contains(&b)),
                    "invalid tuning override for {key}"
                );
            }
        }
    }
    Ok(())
}

fn check_columns(columns: &[InventoryColumn], identifier: &str) -> Result<()> {
    ensure!(
        columns.first().is_some_and(|c| c.key == identifier),
        "expected {identifier} as the first column"
    );
    let mut keys = BTreeSet::new();
    for column in columns {
        ensure!(
            FIELD.is_match(&column.key) && keys.insert(&column.key) && localized(&column.label),
            "invalid or duplicate inventory column {}",
            column.key
        );
    }
    Ok(())
}

fn check_action(
    action: &Action,
    default: &str,
    architectures: &[String],
    mode: &str,
    versioned: bool,
) -> Result<()> {
    ensure!(localized(&action.label), "missing localized action label");
    if matches!(
        action.id.as_str(),
        "upgrade"
            | "rollback"
            | "uninstall"
            | "drop"
            | "drop-user"
            | "restore"
            | "stop"
            | "restart"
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
        ensure!(
            localized(&f.label)
                && (f.hint.is_empty() || localized(&f.hint))
                && f.display.values().all(localized),
            "incomplete translations for {}",
            f.key
        );
        if f.key == "profile" {
            ensure!(
                matches!(action.id.as_str(), "install" | "upgrade")
                    && f.r#type == "multiple"
                    && !f.required
                    && f.default.is_empty()
                    && action.fields.iter().any(|field| field.key == "build"
                        && field
                            .options
                            .as_deref()
                            .is_some_and(|options| options.iter().any(|s| s == "source"))),
                "optional build modules require a source build selector"
            );
        }
        let catalog = f.choices == "catalog/versions";
        ensure!(
            !f.advanced || !f.required || !f.default.is_empty(),
            "{}: an advanced required field needs a default",
            f.key
        );
        ensure!(
            (f.choices.is_empty() || catalog)
                && (f.key != "version" || catalog)
                && (!catalog
                    || (matches!(action.id.as_str(), "install" | "upgrade")
                        && f.r#type == "select"
                        && f.required
                        && f.key
                            == if mode == "container" {
                                "tag"
                            } else {
                                "version"
                            }
                        && f.options.is_none()
                        && f.default.is_empty()
                        && !f.version_default
                        && f.pattern.is_empty()))
                && (!f.version_default
                    || (f.key == "tag"
                        && mode == "container"
                        && f.r#type == "text"
                        && f.default.is_empty())),
            "invalid release field {}",
            f.key
        );
        let options = f.options.as_deref().unwrap_or_default();
        if let Some(req) = &f.source_requirements {
            ensure!(
                matches!(action.id.as_str(), "install" | "upgrade")
                    && f.key == "build"
                    && f.r#type == "select"
                    && options.iter().any(|option| option == "source"),
                "source_requirements require an install or upgrade source build option"
            );
            ensure!(
                (req.min_ram_mb.is_some() || req.min_disk_mb.is_some())
                    && req.min_ram_mb != Some(0)
                    && req.min_disk_mb != Some(0),
                "specify at least one source requirement in positive MiB"
            );
        }
        if !f.option_platforms.is_empty() {
            ensure!(
                matches!(action.id.as_str(), "install" | "upgrade")
                    && f.r#type == "select"
                    && f.choices.is_empty()
                    && options
                        .iter()
                        .any(|name| !f.option_platforms.contains_key(name))
                    && f.option_platforms.iter().all(|(key, targets)| {
                        options.contains(key)
                            && !targets.is_empty()
                            && valid_platforms(targets, architectures)
                    }),
                "invalid option_platforms for {} or no unrestricted choice",
                f.key
            );
        }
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
    ensure!(
        resource.is_empty()
            || (versioned && action.id != "install" && resource == "version")
            || keys.contains(resource),
        "unknown field reference {resource}"
    );
    Ok(())
}
