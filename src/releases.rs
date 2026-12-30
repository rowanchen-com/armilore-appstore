use crate::{schema::Release, tree};
use anyhow::{Context, Result, ensure};
use jiff::civil::Date;
use regex::Regex;
use serde::Serialize;
use std::{collections::BTreeSet, fs, path::Path, sync::LazyLock};

static NUMERIC: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"^(0|[1-9][0-9]{0,7})\.(0|[1-9][0-9]{0,7})(\.(0|[1-9][0-9]{0,7})){0,2}$").unwrap()
});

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
    tag: String,
    #[serde(skip_serializing_if = "str::is_empty")]
    source_sha256: &'a str,
}

#[derive(Default)]
pub struct Releases {
    items: Vec<Release>,
}

impl Releases {
    pub fn read(root: &Path, target: &crate::schema::Manifest) -> Result<Self> {
        let id = &target.id;
        let mode = target.deployment.as_str();
        let versions = root.join("versions");
        let mut result = Self::default();
        for entry in fs::read_dir(versions).context("missing versions directory")? {
            let entry = entry?;
            let name = entry
                .file_name()
                .into_string()
                .map_err(|_| anyhow::anyhow!("invalid version path"))?;
            ensure!(
                entry.file_type()?.is_dir() && valid_name(&name),
                "invalid version {name}"
            );
            let release: Release = tree::yaml(&entry.path().join("data.yml"))?;
            ensure!(release.version == name, "{name}: version mismatch");
            if mode == "container" && !target.lifecycle.upgrade_scope.is_empty() {
                ensure!(
                    numeric(&name)
                        && release
                            .image
                            .rsplit_once(':')
                            .is_some_and(|(_, tag)| tag == name),
                    "{id}/{name}: scoped image must match a numeric release version"
                );
            }
            let hash = &release.source_sha256;
            ensure!(
                hash.is_empty()
                    || (hash.len() == 64
                        && hash
                            .bytes()
                            .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())),
                "{name}: invalid source_sha256"
            );
            if mode == "standalone" {
                ensure!(
                    release.image.is_empty(),
                    "{id}/{name}: image settings require a container"
                );
            } else {
                ensure!(
                    hash.is_empty(),
                    "{id}/{name}: a container cannot declare a source archive"
                );
            }
            validate_assets(&entry.path(), &release, mode)
                .with_context(|| format!("version {name}"))?;
            result.items.push(release);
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
        ensure!(
            result
                .items
                .iter()
                .any(|release| release.version == target.version),
            "{id}: missing default release {}",
            target.version
        );
        Ok(result)
    }

    pub fn matrix(&self, id: &str, select: &str, require_source: bool) -> Result<Vec<Build<'_>>> {
        let mut builds = Vec::new();
        for item in &self.items {
            if select != "all" && select != item.version {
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
                tag: format!("pkg-{id}-{}", item.version),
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
        let (image, tag) = release
            .image
            .rsplit_once(':')
            .context("missing image tag")?;
        ensure!(
            !image.is_empty()
                && !tag.is_empty()
                && tag.len() <= 128
                && !tag.starts_with(['-', '.'])
                && tag
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"._-".contains(&b)),
            "invalid release image tag"
        );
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
