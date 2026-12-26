use crate::{schema::Release, tree};
use anyhow::{Context, Result, ensure};
use jiff::civil::Date;
use regex::Regex;
use serde::Serialize;
use std::{collections::BTreeSet, fs, path::Path, sync::LazyLock};

static NUMERIC: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^(0|[1-9][0-9]{0,7})\.(0|[1-9][0-9]{0,7})(\.(0|[1-9][0-9]{0,7})){0,2}$").unwrap()
});
static TAG: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$").unwrap());

pub fn numeric(value: &str) -> bool {
    NUMERIC.is_match(value)
}

pub fn valid_name(name: &str) -> bool {
    numeric(name)
        || (name.len() == 10
            && name.as_bytes().get(4) == Some(&b'.')
            && name.as_bytes().get(7) == Some(&b'.')
            && name.bytes().all(|b| b.is_ascii_digit() || b == b'.')
            && Date::strptime("%Y.%m.%d", name).is_ok())
}

fn order(v: &str) -> [u32; 4] {
    let mut parts = [0; 4];
    for (part, n) in v.split('.').zip(&mut parts) {
        *n = part.parse().expect("validated numeric release");
    }
    parts
}

#[derive(Serialize)]
pub struct Build<'a> {
    version: &'a str,
    tag: &'a str,
    #[serde(skip_serializing_if = "str::is_empty")]
    source_sha256: &'a str,
}

#[derive(Default)]
pub struct Releases {
    items: Vec<Release>,
    pub default: String,
}

impl Releases {
    pub fn read(root: &Path, id: &str, mode: &str) -> Result<Self> {
        let versions = root.join("versions");
        let mut result = Self::default();
        let mut tags = BTreeSet::new();
        if versions.try_exists()? {
            for entry in fs::read_dir(versions)? {
                let entry = entry?;
                let name = entry
                    .file_name()
                    .into_string()
                    .map_err(|_| anyhow::anyhow!("invalid version path"))?;
                ensure!(
                    entry.file_type()?.is_dir() && valid_name(&name),
                    "invalid version {name}"
                );
                let mut release: Release = tree::yaml(&entry.path().join("data.yml"))?;
                ensure!(release.version == name, "{name}: version mismatch");
                let hash = &release.source_sha256;
                ensure!(
                    hash.is_empty()
                        || (hash.len() == 64
                            && hash
                                .bytes()
                                .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())),
                    "{name}: invalid source_sha256"
                );
                if !release.release_tag.is_empty() {
                    ensure!(
                        TAG.is_match(&release.release_tag),
                        "{name}: invalid release_tag"
                    );
                }
                if mode == "standalone" {
                    let prefix = format!("pkg-{id}");
                    let tag = &mut release.release_tag;
                    if tag.is_empty() {
                        *tag = format!("{prefix}-{name}");
                    }
                    ensure!(
                        TAG.is_match(tag)
                            && (tag.as_str() == prefix || tag.starts_with(&format!("{prefix}-")))
                            && !tag.contains("..")
                            && !tag.ends_with('.')
                            && !tag.ends_with(".lock")
                            && tags.insert(tag.clone()),
                        "{name}: invalid or duplicate tag {tag}"
                    );
                }
                if release.default {
                    ensure!(result.default.is_empty(), "multiple default releases");
                    result.default = name.clone();
                }
                validate_assets(&entry.path(), &release, mode)
                    .with_context(|| format!("version {name}"))?;
                result.items.push(release);
            }
        }
        result.items.sort_by_key(|r| order(&r.version));
        for pair in result.items.windows(2) {
            ensure!(
                order(&pair[0].version) != order(&pair[1].version),
                "equivalent releases {} and {}",
                pair[0].version,
                pair[1].version
            );
        }
        if result.default.is_empty()
            && let Some(last) = result.items.last()
        {
            result.default = last.version.clone();
        }
        ensure!(
            mode != "container" || !result.default.is_empty(),
            "missing container version"
        );
        Ok(result)
    }

    pub fn matrix(&self, select: &str, require_source: bool) -> Result<Vec<Build<'_>>> {
        let mut builds = Vec::new();
        for item in &self.items {
            if select != "all"
                && select != item.version
                && !(select == "default" && self.default == item.version)
            {
                continue;
            }
            if require_source {
                ensure!(
                    numeric(&item.version)
                        && item.version.split('.').count() == 3
                        && !item.source_sha256.is_empty(),
                    "{}: expected exact version and source_sha256",
                    item.version
                );
            }
            builds.push(Build {
                version: &item.version,
                tag: &item.release_tag,
                source_sha256: &item.source_sha256,
            });
        }
        ensure!(!builds.is_empty(), "no release matches {select}");
        Ok(builds)
    }
}

fn validate_assets(dir: &Path, release: &Release, mode: &str) -> Result<()> {
    let mut declared = BTreeSet::new();
    for file in &release.files {
        ensure!(
            file != "data.yml" && tree::ASSET.is_match(file) && declared.insert(file.as_str()),
            "invalid or duplicate version file {file}"
        );
        tree::require_file(&dir.join(file))?;
        let default = dir.join("../../defaults").join(file);
        if default.try_exists()? {
            ensure!(
                fs::read(&default)? != fs::read(dir.join(file))?,
                "{file} duplicates the application default"
            );
        }
        if file == "sources.ini" {
            ensure!(
                release.source_sha256.is_empty(),
                "conflicting installation sources"
            );
            validate_binary_sources(&dir.join(file), &release.version)?;
        }
    }
    ensure!(
        fs::read_dir(dir)?
            .collect::<std::io::Result<Vec<_>>>()?
            .len()
            == declared.len() + 1,
        "unexpected version file"
    );
    if mode == "container" {
        ensure!(!release.image.is_empty(), "missing image");
        let compose: yaml_serde::Value = tree::yaml(&dir.join("docker-compose.yml"))?;
        ensure!(
            compose["services"]
                .as_mapping()
                .is_some_and(|s| !s.is_empty()),
            "invalid Compose services"
        );
    }
    Ok(())
}

/// One immutable URL and digest per platform. Do not allow ambiguous keys, mirrors
/// with query parameters, or a helper archive to stand in for the service itself.
fn validate_binary_sources(path: &Path, version: &str) -> Result<()> {
    static PLATFORM: LazyLock<Regex> =
        LazyLock::new(|| Regex::new(r"^(mongosh-)?(amd64|arm64)(-[a-z][a-z0-9]*)?$").unwrap());
    static ARCHIVE: LazyLock<Regex> = LazyLock::new(|| {
        Regex::new(r"^https://[a-z0-9.-]+/[a-zA-Z0-9._/-]+\.(tgz|tar\.gz)$").unwrap()
    });
    let text = fs::read_to_string(path)?;
    let mut unique = BTreeSet::new();
    let mut architectures = BTreeSet::new();
    for line in text.lines() {
        let (target, row) = line.split_once('=').context("invalid binary target")?;
        let (hash, url) = row.split_once(' ').context("missing digest or URL")?;
        let target_match = PLATFORM
            .captures(target)
            .context("invalid binary platform")?;
        ensure!(unique.insert(target), "duplicate binary target {target}");
        ensure!(
            matches!(hash.len(), 64 | 128)
                && hash
                    .bytes()
                    .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
                && ARCHIVE.is_match(url)
                && !url.contains(".."),
            "{target}: invalid binary URL or digest"
        );
        if target_match.get(1).is_none() {
            ensure!(url.contains(version), "{target}: incorrect binary version");
            architectures.insert(target_match[2].to_owned());
        }
    }
    ensure!(
        architectures.len() == 2,
        "missing amd64 or arm64 service archive"
    );
    if unique.iter().any(|key| key.starts_with("mongosh-")) {
        ensure!(
            unique.contains("mongosh-arm64") && unique.contains("mongosh-amd64"),
            "missing mongosh package"
        );
    }
    Ok(())
}
