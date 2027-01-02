//! Application deployment and form contracts.
mod capabilities;

use super::{FIELD, panel_version};
use crate::{
    schema::{Action, INSTANCE, InventoryColumn, Labels, Manifest, SOCKET_DIR},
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
    ensure!(
        keys == fields,
        "tuning form does not cover the declared fields"
    );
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

fn localized(labels: &Labels) -> bool {
    // English and Simplified Chinese are required. Other valid locales are optional.
    ["en", "zh-CN"].iter().all(|lang| {
        labels
            .get(*lang)
            .is_some_and(|text| !text.trim().is_empty())
    }) && labels
        .iter()
        .all(|(tag, text)| tree::valid_locale(tag) && !text.trim().is_empty())
}

fn valid_path(value: &str) -> bool {
    let path = value
        .replace("${ARMILORE_ROOT}", "/root")
        .replace("${ARMILORE_INSTANCE_NAME}", "instance");
    path.starts_with('/')
        && path.split('/').skip(1).all(|part| {
            !matches!(part, "" | "." | "..")
                && part
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b))
        })
}

pub(super) fn check_manifest(target: &Manifest, panel: Option<&Version>) -> Result<()> {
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
        c.architectures.len() == 2 && unique(&c.architectures, &["amd64", "arm64"]),
        "expected both amd64 and arm64"
    );
    ensure!(
        unique(&target.requires, &[]) && unique(&target.conflicts, &[]),
        "invalid dependency list"
    );
    ensure!(
        localized(&target.description),
        "incomplete localized description"
    );
    let mut capabilities = BTreeSet::new();
    for cap in &target.capabilities {
        ensure!(
            matches!(
                cap.as_str(),
                "container"
                    | "container.rebuild"
                    | "container.upgrade_backup"
                    | "database.sql"
                    | "database.redis"
                    | "database.mongo"
                    | "web.nginx"
                    | "web.openresty"
                    | "web.brotli"
                    | "web.modules"
                    | "web.stub_status"
                    | "web.https_guard"
                    | "runtime.fastcgi"
                    | "runtime.node"
                    | "runtime.java"
                    | "runtime.go"
                    | "runtime.python"
                    | "runtime.dotnet"
                    | "runtime.extensions"
            ) && capabilities.insert(cap),
            "unsupported or duplicate capability {cap}"
        );
    }
    ensure!(target.has("container"), "missing container capability");
    ensure!(
        (!target.has("web.openresty") || (target.has("web.nginx") && target.has("web.brotli")))
            && (!target.has("web.brotli") || target.has("web.nginx")),
        "inconsistent web capabilities"
    );
    ensure!(
        [
            "database.sql",
            "database.redis",
            "database.mongo",
            "web.nginx",
            "runtime.fastcgi",
            "runtime.node",
            "runtime.java",
            "runtime.go",
            "runtime.python",
            "runtime.dotnet"
        ]
        .into_iter()
        .filter(|cap| target.has(cap))
        .count()
            <= 1,
        "incompatible service capabilities"
    );
    let mut hosts = BTreeSet::new();
    let mut destinations = BTreeSet::new();
    for mount in &target.mounts {
        ensure!(
            valid_path(&mount.host)
                && valid_path(&mount.container)
                && hosts.insert(&mount.host)
                && destinations.insert(&mount.container)
                && localized(&mount.description),
            "invalid or duplicate mount {}",
            mount.host
        );
    }
    let mut ids = BTreeSet::new();
    for action in &target.actions {
        ensure!(
            tree::NAME.is_match(&action.id) && ids.insert(action.id.as_str()),
            "invalid or duplicate action {}",
            action.id
        );
        check_action(action).with_context(|| format!("action {}", action.id))?;
    }
    if target.has("container.rebuild") {
        ensure!(
            ids.contains("rebuild") && ids.contains("rollback"),
            "container rebuilds require a rebuild and a recovery action"
        );
    }
    let lifecycle = &target.lifecycle;
    if target.has("runtime.fastcgi") {
        ensure!(
            lifecycle.upgrade_scope == "series"
                && target.has("container.rebuild")
                && !ids.contains("upgrade"),
            "FastCGI releases require reviewed, same-series rebuilds"
        );
    }
    if target.has("container.upgrade_backup") {
        ensure!(
            lifecycle.rollback == "automatic_and_manual"
                && target.has("container.rebuild")
                && ids.contains("upgrade"),
            "offline backups require upgrade, rebuild and verified rollback"
        );
    }
    ensure!(
        lifecycle.verify == "running"
            && matches!(lifecycle.upgrade_scope.as_str(), "" | "major" | "series")
            && matches!(
                lifecycle.rollback.as_str(),
                "automatic" | "automatic_and_manual" | "none"
            )
            && ids.contains("install")
            && (ids.contains("rollback") == (lifecycle.rollback == "automatic_and_manual")),
        "invalid lifecycle or missing corresponding action"
    );
    capabilities::check(target)?;
    check_install_network(target)?;
    check_database(target)?;
    check_workbench(target)
}

fn check_install_network(target: &Manifest) -> Result<()> {
    let install = target
        .actions
        .iter()
        .find(|action| action.id == "install")
        .context("missing installation form")?;
    let field = |key: &str| {
        install
            .fields
            .iter()
            .find(|f| f.key == key)
            .with_context(|| format!("missing install field {key}"))
    };
    let web = target.has("web.nginx");
    let fastcgi = target.has("runtime.fastcgi");
    let bind = field("bind")?;
    ensure!(
        bind.r#type == "select"
            && bind.required
            && !bind.install_only
            && bind.default == if web { "0.0.0.0" } else { "127.0.0.1" }
            && bind
                .options
                .as_deref()
                .is_some_and(|opts| opts == ["127.0.0.1", "0.0.0.0"]),
        "invalid network binding choices or default"
    );
    let mut defaults = BTreeSet::new();
    for port in install
        .fields
        .iter()
        .filter(|f| f.key == "port" || f.key.ends_with("_port"))
    {
        ensure!(
            port.r#type == "text"
                && port.required
                && !port.install_only
                && port.pattern == "[1-9][0-9]{0,4}"
                && port
                    .default
                    .parse::<u16>()
                    .is_ok_and(|n| n > 0 && defaults.insert(n)),
            "invalid or overlapping port {}",
            port.key
        );
    }
    if web {
        let directory = field("site_dir")?;
        ensure!(
            field("http_port")?.default == "80"
                && field("https_port")?.default == "443"
                && directory.r#type == "text"
                && directory.required
                && directory.install_only
                && directory.default == "${ARMILORE_ROOT}/sites",
            "invalid web listener or shared website directory"
        );
    } else if fastcgi {
        let mirror = field("package_mirror")?;
        let note = field("remark")?;
        let sources = ["default", "ustc", "tuna", "aliyun", "tencent", "huawei"];
        ensure!(
            field("fpm_port")?.default == "9000"
                && mirror.r#type == "select"
                && !mirror.required
                && !mirror.install_only
                && mirror.default == "default"
                && mirror
                    .options
                    .as_deref()
                    .is_some_and(|opts| opts == sources)
                && sources.iter().all(|key| mirror.display.contains_key(*key))
                && note.r#type == "text"
                && !note.required
                && !note.install_only
                && note.default.is_empty()
                && note.pattern == ".{0,255}",
            "invalid FastCGI port, package mirror or note"
        );
    } else {
        field("port")?;
    }
    if target.has("database.mongo") {
        let user = field("root_username")?;
        ensure!(
            user.r#type == "text"
                && user.required
                && user.install_only
                && user.default == "root"
                && user.pattern == "[a-zA-Z_][a-zA-Z0-9_-]{0,63}",
            "invalid initialization username"
        );
    }
    Ok(())
}

fn check_database(target: &Manifest) -> Result<()> {
    let sql = target.has("database.sql");
    ensure!(
        sql == target.inventory.is_some(),
        "SQL services must declare an inventory"
    );
    if let Some(inventory) = &target.inventory {
        check_columns(&inventory.columns, "database")?;
        check_columns(&inventory.account_columns, "user")?;
        ensure!(
            matches!(
                (inventory.client.as_str(), inventory.diagnostics.as_str()),
                ("mysql" | "mariadb", "mysql") | ("postgres", "postgres")
            ),
            "invalid SQL client or dialect"
        );
        ensure!(
            !inventory.sql_copy || inventory.sql_import,
            "SQL copy requires import support"
        );
        ensure!(
            target.has("container.upgrade_backup"),
            "SQL upgrades require a backup"
        );
    }
    if sql || target.has("database.redis") || target.has("database.mongo") {
        let key = if target.has("database.redis") {
            "password"
        } else {
            "root_password"
        };
        ensure!(
            target.actions.iter().any(|a| a.id == "install"
                && a.fields
                    .iter()
                    .any(|f| f.key == key && f.r#type == "password" && f.required)),
            "missing required initialization password {key}"
        );
    }
    Ok(())
}

fn check_workbench(target: &Manifest) -> Result<()> {
    let web = target.has("web.nginx");
    let fastcgi = target.has("runtime.fastcgi");
    let Some(wb) = &target.workbench else {
        ensure!(!web && !fastcgi, "missing web or runtime workbench");
        return Ok(());
    };
    let has = |id: &str| {
        target
            .actions
            .iter()
            .any(|a| a.id == id && !a.destructive && a.fields.is_empty())
    };
    ensure!(
        match wb.config_check.as_str() {
            "" => true,
            "test" => has("test"),
            "test-reload" => has("test") && has("reload"),
            _ => false,
        },
        "invalid configuration check or missing workbench action"
    );
    if web || fastcgi {
        ensure!(
            wb.config_check == "test-reload"
                && !wb.tuning.is_empty()
                && wb.log_path.starts_with(&format!("{INSTANCE}/logs/")),
            "expected test-reload, tuning and instance logs"
        );
    }
    if web {
        ensure!(
            wb.tuning == "nginx" && wb.config_path == format!("{INSTANCE}/conf/nginx.conf"),
            "invalid web server configuration or tuning"
        );
    }
    if fastcgi {
        ensure!(
            wb.fastcgi_socket == format!("{SOCKET_DIR}/php-fpm.sock")
                && wb.config_path == format!("{INSTANCE}/conf/php.ini")
                && wb.secondary_config_path == format!("{INSTANCE}/conf/php-fpm.d/www.conf")
                && wb.global_config_path == format!("{INSTANCE}/conf/php-fpm.conf")
                && wb.log_path == format!("{INSTANCE}/logs/php-fpm.log")
                && wb.slow_log_path == format!("{INSTANCE}/logs/slow.log")
                && wb.tuning == "php",
            "invalid FastCGI socket, configuration or tuning"
        );
        for directive in [
            "short_open_tag",
            "date.timezone",
            "display_errors",
            "error_reporting",
            "memory_limit",
            "cgi.fix_pathinfo",
            "expose_php",
            "default_socket_timeout",
            "disable_functions",
            "file_uploads",
            "upload_max_filesize",
            "post_max_size",
            "max_file_uploads",
            "max_execution_time",
            "max_input_time",
        ] {
            ensure!(
                wb.tune_fields
                    .iter()
                    .any(|field| field.key == directive.replace('.', "_")
                        && field.format == "ini"
                        && field.directive == directive
                        && matches!(field.target.as_str(), "" | "primary")),
                "missing runtime INI directive {directive}"
            );
        }
        for directive in [
            "pm",
            "pm.max_children",
            "pm.start_servers",
            "pm.min_spare_servers",
            "pm.max_spare_servers",
            "pm.max_requests",
            "pm.process_idle_timeout",
            "request_terminate_timeout",
            "request_slowlog_timeout",
        ] {
            ensure!(
                wb.tune_fields
                    .iter()
                    .any(|field| field.key == directive.replace('.', "_")
                        && field.format == "section_ini"
                        && field.section == "www"
                        && field.target == "secondary"
                        && (field.directive == directive
                            || (field.directive.is_empty() && field.key == directive))),
                "missing FastCGI pool directive {directive}"
            );
        }
        // The socket pool is edited directly. TCP directives with the same
        // names must be routed to a separate file and section.
        let tcp = wb
            .tune_overrides
            .iter()
            .find(|layer| layer.path == "php-fpm.d/tcp.conf" && layer.section == "tcp")
            .context("missing FastCGI TCP pool")?;
        for (key, directive) in [
            ("tcp_max_children", "pm.max_children"),
            ("tcp_idle_timeout", "pm.process_idle_timeout"),
            ("tcp_max_requests", "pm.max_requests"),
        ] {
            ensure!(
                tcp.fields.get(key).is_some_and(|value| value == directive)
                    && wb.tune_fields.iter().any(|field| field.key == key
                        && field.format == "section_ini"
                        && field.section == "tcp"
                        && field.target == "secondary"
                        && field.directive == directive),
                "invalid FastCGI TCP pool setting {key}"
            );
        }
    } else {
        ensure!(
            wb.fastcgi_socket.is_empty()
                && wb.global_config_path.is_empty()
                && wb.slow_log_path.is_empty(),
            "unexpected FastCGI settings"
        );
    }
    for path in [
        &wb.config_path,
        &wb.secondary_config_path,
        &wb.global_config_path,
        &wb.log_path,
        &wb.slow_log_path,
    ] {
        if !path.is_empty() {
            ensure!(
                valid_path(path)
                    && path
                        .strip_prefix(INSTANCE)
                        .is_some_and(|rest| rest.starts_with('/') && !rest.contains('$'))
                    && target
                        .mounts
                        .iter()
                        .any(|m| path == &m.host || path.starts_with(&format!("{}/", m.host))),
                "workbench file must belong to an instance bind mount: {path}"
            );
        }
    }
    ensure!(
        (!wb.config_path.is_empty()
            || (wb.config_check.is_empty()
                && wb.tuning.is_empty()
                && wb.secondary_config_path.is_empty()))
            && (wb.secondary_label.is_empty() || !wb.secondary_config_path.is_empty()),
        "missing workbench configuration path"
    );
    ensure!(
        wb.tuning.is_empty() == wb.tune_fields.is_empty(),
        "incomplete tuning contract"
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
                    "terminated" | "ini" | "section_ini" | "quoted" | "directive" | "yaml"
                )
                && (f.format != "yaml"
                    || f.directive.split('.').all(|segment| !segment.is_empty()
                        && segment
                            .bytes()
                            .all(|b| b.is_ascii_alphanumeric() || b == b'_')))
                && (f.format != "section_ini" || !f.section.trim().is_empty())
                && (f.format != "terminated" || FIELD.is_match(&f.section))
                && matches!(f.target.as_str(), "" | "primary" | "secondary")
                && (f.target != "secondary" || !wb.secondary_config_path.is_empty()),
            "invalid tuning field {}",
            f.key
        );
    }
    let mut paths = BTreeSet::new();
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
                wb.tune_fields
                    .iter()
                    .any(|f| f.key == *key && matches!(f.format.as_str(), "ini" | "section_ini"))
                    && !directive.is_empty()
                    && directive
                        .bytes()
                        .all(|b| b.is_ascii_alphanumeric() || b"._-[]".contains(&b)),
                "invalid tuning override for {key}"
            );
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

fn check_action(action: &Action) -> Result<()> {
    ensure!(localized(&action.label), "missing localized action label");
    match action.id.as_str() {
        "upgrade"
        | "rollback"
        | "uninstall"
        | "rebuild"
        | "stop"
        | "restart"
        | "extension-uninstall" => {
            ensure!(action.destructive, "confirmation required");
        }
        "install" | "start" | "test" | "reload" | "logs" | "modules-apply"
        | "extension-install" | "extensions-apply" => {}
        _ => anyhow::bail!("unsupported container action"),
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
                "text" | "password" | "select" | "multiselect"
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
        ensure!(
            !f.install_only || (action.id == "install" && f.key != "bind"),
            "{}: invalid install_only field",
            f.key
        );
        ensure!(
            !f.advanced || !f.required || !f.default.is_empty(),
            "{}: an advanced required field needs a default",
            f.key
        );
        if f.key == "tag" {
            ensure!(
                matches!(action.id.as_str(), "install" | "upgrade")
                    && f.choices == "catalog/versions"
                    && f.required
                    && f.r#type == "select"
                    && f.options.is_none()
                    && f.default.is_empty()
                    && f.pattern.is_empty(),
                "invalid catalog release selector"
            );
        } else {
            ensure!(
                f.choices.is_empty(),
                "unexpected catalog choices for {}",
                f.key
            );
        }
        let options = f.options.as_deref().unwrap_or_default();
        let value = f.default.as_str();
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
        if f.r#type == "multiselect" {
            capabilities::check_selection(action, f)?;
            continue;
        }
        ensure!(
            value.is_empty() || options.is_empty() || options.iter().any(|v| v == value),
            "{}: default missing from options",
            f.key
        );
    }
    ensure!(
        !matches!(action.id.as_str(), "install" | "upgrade") || keys.contains("tag"),
        "missing catalog release selector"
    );
    ensure!(
        resource.is_empty() || keys.contains(resource),
        "unknown field reference {resource}"
    );
    Ok(())
}
