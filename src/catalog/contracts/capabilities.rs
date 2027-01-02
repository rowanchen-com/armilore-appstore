//! Match advertised capabilities to their install form and task inputs.
use super::{FIELD, localized};
use crate::{
    schema::{Action, Extensions, Field, Manifest},
    tree,
};
use anyhow::{Context, Result, ensure};
use regex::Regex;
use std::{collections::BTreeSet, sync::LazyLock};

static PACKAGE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^[a-z0-9]+(?:[._-][a-z0-9]+)*/[a-z0-9]+(?:[._-][a-z0-9]+)*$").unwrap()
});

pub(super) fn check_selection(action: &Action, field: &Field) -> Result<()> {
    let choices = field.options.as_deref().unwrap_or_default();
    let mut allowed = BTreeSet::new();
    ensure!(
        matches!(
            (action.id.as_str(), field.key.as_str()),
            ("install", "modules" | "extensions") | ("modules-apply", "modules")
        ) && !choices.is_empty()
            && choices
                .iter()
                .all(|v| FIELD.is_match(v) && allowed.insert(v.as_str()))
            && field.display.keys().all(|v| allowed.contains(v.as_str()))
            && field.choices.is_empty()
            && field.pattern.is_empty(),
        "invalid multiselect field {}",
        field.key
    );
    let mut selected = BTreeSet::new();
    ensure!(
        field.default.is_empty()
            || field
                .default
                .split(',')
                .all(|v| allowed.contains(v) && selected.insert(v)),
        "unknown or duplicate selection in {}",
        field.key
    );
    Ok(())
}

pub(super) fn check(manifest: &Manifest) -> Result<()> {
    let web = manifest.has("web.nginx");
    let modules = manifest.has("web.modules");
    let runtime = manifest.has("runtime.extensions");
    ensure!(
        (!modules || web)
            && (!manifest.has("web.stub_status") || web)
            && (!manifest.has("web.https_guard") || web)
            && (!runtime || manifest.has("runtime.fastcgi")),
        "capability requires a matching engine or runtime"
    );
    let action = |id: &str| manifest.actions.iter().find(|a| a.id == id);
    let install = action("install").context("missing installation form")?;
    let selector = |key: &str| install.fields.iter().find(|f| f.key == key);
    for (enabled, name) in [(modules, "modules"), (runtime, "extensions")] {
        let field = selector(name);
        ensure!(
            enabled == field.is_some(),
            "inconsistent {name} capability and selector"
        );
        if let Some(f) = field {
            ensure!(
                f.r#type == "multiselect" && f.install_only && !f.required,
                "expected optional installation selector for {name}"
            );
        }
    }

    let apply = action("modules-apply");
    ensure!(
        apply.is_some() == modules,
        "missing or unexpected module action"
    );
    if let Some(apply) = apply {
        let select = selector("modules").context("missing module selector")?;
        ensure!(
            matches!(apply.fields.as_slice(), [f] if f.key == "modules"
                && f.r#type == "multiselect" && f.options == select.options
                && !f.required && f.default.is_empty()),
            "module action must accept the same choices, including an empty selection"
        );
    }

    for id in ["extension-install", "extension-uninstall"] {
        let hook = action(id);
        ensure!(
            hook.is_some() == runtime,
            "missing or unexpected action {id}"
        );
        if let Some(hook) = hook {
            ensure!(
                matches!(hook.fields.as_slice(), [f] if f.key == "extension"
                    && f.r#type == "text" && f.required && f.default.is_empty()),
                "invalid extension hook {id}"
            );
        }
    }
    let catalog = manifest
        .workbench
        .as_ref()
        .and_then(|w| w.extensions.as_ref());
    ensure!(
        catalog.is_some() == runtime,
        "missing or unexpected extension catalog"
    );
    if let Some(catalog) = catalog {
        check_catalog(
            catalog,
            selector("extensions").context("missing extension selector")?,
        )?;
    }
    Ok(())
}

fn check_catalog(catalog: &Extensions, field: &Field) -> Result<()> {
    let mut names = BTreeSet::new();
    ensure!(
        !catalog.core.is_empty()
            && catalog
                .core
                .iter()
                .all(|name| FIELD.is_match(name) && names.insert(name)),
        "invalid or duplicate core extension"
    );
    let mut packages = BTreeSet::new();
    let mut optional = BTreeSet::new();
    for ext in &catalog.optional {
        let mut versions = BTreeSet::new();
        ensure!(
            FIELD.is_match(&ext.name)
                && names.insert(&ext.name)
                && tree::NAME.is_match(&ext.category)
                && localized(&ext.description)
                && ext.pie.as_ref().is_none_or(|name| name.len() <= 128
                    && PACKAGE.is_match(name)
                    && packages.insert(name))
                && !ext.supported_versions.is_empty()
                && ext
                    .supported_versions
                    .iter()
                    .all(|v| crate::releases::numeric(v)
                        && v.matches('.').count() == 1
                        && versions.insert(v)),
            "invalid extension {}",
            ext.name
        );
        optional.insert(&ext.name);
    }
    ensure!(
        optional == field.options.iter().flatten().collect::<BTreeSet<_>>(),
        "extension selector differs from catalog"
    );
    let mut ids = BTreeSet::new();
    for preset in &catalog.presets {
        let mut seen = BTreeSet::new();
        ensure!(
            tree::NAME.is_match(&preset.id)
                && ids.insert(preset.id.as_str())
                && localized(&preset.label)
                && preset
                    .extensions
                    .iter()
                    .all(|v| optional.contains(v) && seen.insert(v)),
            "invalid extension preset {}",
            preset.id
        );
        if preset.id == "default" {
            ensure!(
                preset.extensions.join(",") == field.default,
                "default preset differs from installation defaults"
            );
        }
    }
    ensure!(ids.contains("default"), "missing default extension preset");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    fn package(id: &str) -> Manifest {
        tree::yaml(
            &Path::new(env!("CARGO_MANIFEST_DIR"))
                .join("apps")
                .join(id)
                .join("data.yml"),
        )
        .unwrap()
    }

    #[test]
    fn catalog_and_compose_contracts() {
        let apps = Path::new(env!("CARGO_MANIFEST_DIR")).join("apps");
        crate::catalog::validate(&apps, None).unwrap();
    }

    #[test]
    fn tuning_fields_and_forms_are_checked_in_both_directions() {
        let tuning = Path::new(env!("CARGO_MANIFEST_DIR")).join("apps/shared/tuning");
        for id in ["memcached", "mongodb", "redis", "openresty"] {
            let mut workbench = package(id).workbench.unwrap();
            let path = tuning.join(format!("{}.yml", workbench.tuning));
            super::super::validate_tuning(&path, &workbench).unwrap();
            workbench.tune_fields.pop().unwrap();
            assert!(super::super::validate_tuning(&path, &workbench).is_err());
        }
    }

    #[test]
    fn runtime_updates_require_a_same_series_rebuild() {
        let mut runtime = package("php");
        super::super::check_manifest(&runtime, None).unwrap();
        assert_eq!(runtime.lifecycle.upgrade_scope, "series");
        assert!(runtime.actions.iter().any(|action| action.id == "rebuild"));
        assert!(!runtime.actions.iter().any(|action| action.id == "upgrade"));
        runtime.lifecycle.upgrade_scope = "major".into();
        assert!(super::super::check_manifest(&runtime, None).is_err());
        let engine = package("openresty");
        assert_eq!(engine.lifecycle.upgrade_scope, "major");
        runtime.lifecycle.upgrade_scope = "series".into();
        runtime.actions.push(
            engine
                .actions
                .into_iter()
                .find(|action| action.id == "upgrade")
                .unwrap(),
        );
        assert!(super::super::check_manifest(&runtime, None).is_err());
    }

    #[test]
    fn runtime_inventory_includes_all_builtin_templates() {
        let catalog = package("php").workbench.unwrap().extensions.unwrap();
        let ids: Vec<_> = catalog.presets.iter().map(|p| p.id.as_str()).collect();
        assert_eq!(
            ids,
            [
                "default",
                "wordpress",
                "laravel",
                "flarum",
                "pbootcms",
                "seacms",
                "typecho",
                "dev",
            ]
        );
        assert_eq!(catalog.core.len(), 10);
        assert_eq!(catalog.optional.len(), 26);
    }

    #[test]
    fn default_selection_must_work_on_every_runtime_series() {
        let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("apps/php");
        let mut app = package("php");
        let spec = app.workbench.as_mut().unwrap().extensions.as_mut().unwrap();
        let preset = spec.presets.iter().find(|p| p.id == "default").unwrap();
        let ext = spec
            .optional
            .iter_mut()
            .find(|e| preset.extensions.contains(&e.name))
            .unwrap();
        ext.supported_versions.pop().unwrap();
        let err = crate::releases::validate(&dir, &app).unwrap_err();
        assert!(
            err.to_string()
                .contains("must support every offered runtime series")
        );
    }

    #[test]
    fn module_fields_must_match_and_accept_empty_selections() {
        let mut app = package("openresty");
        super::super::check_manifest(&app, None).unwrap();
        let apply = app
            .actions
            .iter_mut()
            .find(|a| a.id == "modules-apply")
            .unwrap();
        apply.fields[0].default = "geoip2,geoip2".into();
        assert!(super::super::check_action(apply).is_err());
        apply.fields[0].default.clear();
        apply.fields[0].options.as_mut().unwrap().pop();
        assert!(check(&app).is_err());
    }

    #[test]
    fn invalid_extension_metadata_is_rejected() {
        let mut app = package("php");
        super::super::check_manifest(&app, None).unwrap();
        let spec = app.workbench.as_mut().unwrap().extensions.as_mut().unwrap();
        let core = spec.core[0].clone();
        spec.presets[0].extensions.push(core);
        assert!(check(&app).is_err());
        let spec = app.workbench.as_mut().unwrap().extensions.as_mut().unwrap();
        spec.presets[0].extensions.pop();
        spec.optional[0].pie = Some("vendor/package;".into());
        assert!(check(&app).is_err());
    }

    #[test]
    fn reject_engine_capabilities_without_an_engine() {
        for capability in [
            "web.modules",
            "web.stub_status",
            "web.https_guard",
            "runtime.extensions",
        ] {
            let mut app = package("dbx");
            app.capabilities.push(capability.into());
            assert!(check(&app).is_err());
        }
    }
}
