//! Validate release metadata against the actual Compose project used on install.
use crate::{
    schema::{INSTANCE, Manifest, Release, SOCKET_DIR},
    tree,
};
use anyhow::{Context, Result, ensure};
use regex::Regex;
use serde::Deserialize;
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, BTreeSet},
    fs,
    path::Path,
    sync::LazyLock,
};

static NUMERIC: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^(0|[1-9][0-9]{0,7})\.(0|[1-9][0-9]{0,7})(\.(0|[1-9][0-9]{0,7})){0,2}$").unwrap()
});

pub fn numeric(value: &str) -> bool {
    NUMERIC.is_match(value)
}

fn order(v: &str) -> [u32; 4] {
    let mut parts = [0; 4];
    for (part, n) in v.split('.').zip(&mut parts) {
        *n = part.parse().expect("validated numeric release");
    }
    parts
}

pub fn validate(root: &Path, manifest: &Manifest) -> Result<()> {
    let mut versions = BTreeSet::new();
    let mut has_default = false;
    for entry in fs::read_dir(root.join("versions")).context("missing versions directory")? {
        let entry = entry?;
        let name = entry
            .file_name()
            .into_string()
            .map_err(|_| anyhow::anyhow!("invalid version path"))?;
        ensure!(
            entry.file_type()?.is_dir() && numeric(&name),
            "invalid version {name}"
        );
        ensure!(versions.insert(order(&name)), "equivalent release {name}");
        let dir = entry.path();
        let release: Release = tree::yaml(&dir.join("data.yml"))?;
        ensure!(release.version == name, "{name}: version mismatch");
        validate_assets(&dir, &release).with_context(|| format!("version {name}"))?;
        validate_compose(&dir, &release, manifest).with_context(|| format!("version {name}"))?;
        has_default |= name == manifest.version;
    }
    ensure!(has_default, "missing default release {}", manifest.version);
    if let Some(extensions) = manifest
        .workbench
        .as_ref()
        .and_then(|w| w.extensions.as_ref())
    {
        let series: BTreeSet<_> = versions
            .iter()
            .map(|v| format!("{}.{}", v[0], v[1]))
            .collect();
        let defaults = &extensions
            .presets
            .iter()
            .find(|p| p.id == "default")
            .context("missing default extension preset")?
            .extensions;
        for ext in &extensions.optional {
            ensure!(
                ext.supported_versions.iter().all(|v| series.contains(v)),
                "{} references an unknown runtime series",
                ext.name
            );
            ensure!(
                !defaults.contains(&ext.name)
                    || series.iter().all(|v| ext.supported_versions.contains(v)),
                "default extension {} must support every offered runtime series",
                ext.name
            );
        }
    }
    Ok(())
}

fn validate_assets(dir: &Path, release: &Release) -> Result<()> {
    let mut declared = BTreeSet::new();
    for file in &release.files {
        ensure!(
            file != "data.yml" && tree::ASSET.is_match(file) && declared.insert(file.as_str()),
            "invalid or duplicate version file {file}"
        );
        tree::require_file(&dir.join(file))?;
        if file != "docker-compose.yml" {
            let default = dir.join("../../defaults").join(file);
            tree::require_file(&default)?;
            ensure!(
                fs::read(&default)? != fs::read(dir.join(file))?,
                "{file} duplicates the application default"
            );
        }
    }
    ensure!(
        declared.contains("docker-compose.yml"),
        "missing docker-compose.yml"
    );
    ensure!(
        fs::read_dir(dir)?
            .collect::<std::io::Result<Vec<_>>>()?
            .len()
            == declared.len() + 1,
        "unexpected version file"
    );
    Ok(())
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Compose {
    services: BTreeMap<String, Service>,
}

#[derive(Deserialize)]
struct Service {
    image: String,
    container_name: String,
    #[serde(default)]
    volumes: Vec<String>,
    #[serde(default)]
    network_mode: String,
    command: Option<Value>,
    environment: Option<Value>,
    build: Option<Value>,
    ports: Option<Vec<String>>,
}

fn validate_compose(dir: &Path, release: &Release, manifest: &Manifest) -> Result<()> {
    static REPOSITORY: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^[a-z0-9]+(?:[._/-][a-z0-9]+)*$").unwrap());
    let compose: Compose = tree::yaml(&dir.join("docker-compose.yml"))?;
    ensure!(
        compose.services.len() == 1,
        "expected one managed Compose service"
    );
    let (name, service) = compose
        .services
        .first_key_value()
        .context("missing Compose service")?;
    ensure!(
        tree::NAME.is_match(name)
            && service.container_name == "${ARMILORE_CONTAINER_NAME}"
            && service.build.is_none(),
        "expected a named container with an existing image"
    );
    let (repo, tag) = release
        .image
        .rsplit_once(':')
        .context("missing image tag")?;
    let suffix = if manifest.has("runtime.fastcgi") {
        "-fpm"
    } else {
        ""
    };
    ensure!(
        REPOSITORY.is_match(repo) && tag == format!("{}{suffix}", release.version),
        "image must match its numeric release and runtime suffix"
    );
    ensure!(
        ["${APP_IMAGE_TAG}", "${APP_IMAGE_TAG:?Missing image tag}"]
            .iter()
            .any(|v| service.image == format!("{repo}:{v}{suffix}")),
        "Compose image differs from the declared release"
    );
    validate_mounts(manifest, &service.volumes)?;
    if manifest.has("web.nginx") {
        ensure!(
            service.network_mode == "host"
                && service.ports.is_none()
                && service.command
                    == Some(json!([
                        "nginx",
                        "-g",
                        "daemon off;",
                        "-c",
                        format!("{INSTANCE}/conf/nginx.conf")
                    ])),
            "expected host networking and foreground nginx with the instance configuration"
        );
    } else if !manifest.has("runtime.fastcgi") {
        let default = manifest
            .actions
            .iter()
            .find(|a| a.id == "install")
            .and_then(|a| a.fields.iter().find(|f| f.key == "port"))
            .context("missing installation port")?
            .default
            .as_str();
        let Some([mapping]) = service.ports.as_deref() else {
            anyhow::bail!("expected a single published service port");
        };
        let prefix = mapping
            .strip_prefix("${")
            .and_then(|s| s.split_once("_BIND_HOST:"))
            .map(|(name, _)| name)
            .context("missing host binding variable")?;
        ensure!(
            service.network_mode.is_empty()
                && !prefix.is_empty()
                && prefix.bytes().all(|b| b.is_ascii_uppercase() || b == b'_')
                && mapping
                    == &format!(
                        "${{{prefix}_BIND_HOST:-127.0.0.1}}:${{{prefix}_PORT:-{default}}}:{default}"
                    ),
            "expected loopback binding and matching install, published and container ports"
        );
        if manifest.has("database.mongo") {
            ensure!(
                service
                    .environment
                    .as_ref()
                    .and_then(|env| env["MONGO_INITDB_ROOT_USERNAME"].as_str())
                    == Some("${MONGO_INITDB_ROOT_USERNAME:-root}"),
                "expected the configured MongoDB initialization username"
            );
        }
    }
    if manifest.has("runtime.fastcgi") {
        if manifest.has("runtime.extensions") {
            let scan = service
                .environment
                .as_ref()
                .and_then(|env| env["PHP_INI_SCAN_DIR"].as_str());
            ensure!(
                scan == Some(
                    "/usr/local/etc/php/extensions.d:/usr/local/etc/php/extensions-enabled:/usr/local/etc/php/conf.d"
                ),
                "expected core, enabled and custom PHP configuration in scan order"
            );
        }
        ensure!(
            service.network_mode.is_empty()
                && service.ports.as_deref().is_some_and(|ports| {
                    ports == ["${PHP_BIND_HOST:-127.0.0.1}:${PHP_FPM_PORT:-9000}:9000"]
                })
                && service.command
                    == Some(json!([
                        "php-fpm",
                        "-F",
                        "-y",
                        format!("{INSTANCE}/conf/php-fpm.conf")
                    ]))
                && service
                    .environment
                    .as_ref()
                    .and_then(|env| env["PHPRC"].as_str())
                    .is_some_and(|path| path == format!("{INSTANCE}/conf/php.ini")),
            "expected PHP-FPM with a private socket and loopback TCP publication"
        );
    }
    Ok(())
}

fn validate_mounts(manifest: &Manifest, volumes: &[String]) -> Result<()> {
    let mut required = BTreeMap::new();
    let same_paths = manifest.has("web.nginx") || manifest.has("runtime.fastcgi");
    if same_paths {
        required.insert(format!("{INSTANCE}/conf"), false);
        required.insert(format!("{INSTANCE}/logs"), false);
        required.insert("${ARMILORE_ROOT}/sites".to_owned(), false);
    }
    if manifest.has("web.nginx") {
        for (path, read_only) in [
            ("panel/cert/sites", true),
            ("docker/sites-runtime/acme", true),
            ("docker/sites-runtime/auth", true),
            ("docker/sites-runtime/cache", false),
            ("docker/run/php", false),
        ] {
            required.insert(format!("${{ARMILORE_ROOT}}/{path}"), read_only);
        }
    }
    if manifest.has("runtime.fastcgi") {
        required.insert(SOCKET_DIR.to_owned(), false);
    }
    let mut declared = BTreeMap::new();
    let mut php_ini = BTreeSet::new();
    if manifest.has("runtime.extensions") {
        php_ini.extend(["extensions-enabled", "conf.d"]);
    }
    for mount in &manifest.mounts {
        let binding = if same_paths && mount.host == "${ARMILORE_ROOT}/sites" {
            let sites = if manifest.has("web.nginx") {
                "${OPENRESTY_SITE_DIR:-${ARMILORE_ROOT}/sites}"
            } else {
                "${ARMILORE_SITES_DIR:-${ARMILORE_ROOT}/sites}"
            };
            format!("{sites}:{sites}")
        } else {
            format!("{}:{}", mount.host, mount.container)
        };
        if let Some(name) = mount.container.strip_prefix("/usr/local/etc/php/") {
            ensure!(
                php_ini.remove(name) && mount.host == format!("{INSTANCE}/conf/{name}"),
                "invalid PHP scan directory"
            );
            declared.insert(binding, Some(true));
        } else if let Some(read_only) = required.remove(&mount.host) {
            ensure!(
                mount.host == mount.container,
                "expected identical bind paths for {}",
                mount.host
            );
            declared.insert(binding, Some(read_only));
        } else {
            ensure!(
                !same_paths && mount.host.starts_with(&format!("{INSTANCE}/")),
                "unexpected host path {}",
                mount.host
            );
            declared.insert(binding, None);
        }
    }
    ensure!(php_ini.is_empty(), "missing PHP scan directory");
    ensure!(
        required.is_empty(),
        "missing required bind mounts: {:?}",
        required.keys()
    );
    for volume in volumes {
        let read_only = volume.ends_with(":ro");
        let binding = volume.strip_suffix(":ro").unwrap_or(volume);
        ensure!(
            declared
                .remove(binding)
                .is_some_and(|mode| mode.is_none_or(|ro| ro == read_only)),
            "undeclared, duplicate or incorrectly protected volume {volume}"
        );
    }
    ensure!(
        declared.is_empty(),
        "missing Compose volumes: {:?}",
        declared.keys()
    );
    Ok(())
}
