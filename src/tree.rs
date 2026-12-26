use crate::releases;
use anyhow::{Context, Result, ensure};
use regex::Regex;
use serde::de::DeserializeOwned;
use std::{fs, io::Cursor, path::Path, sync::LazyLock};
use walkdir::WalkDir;

pub static NAME: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[a-z][a-z0-9]*(-[a-z0-9]+)*$").unwrap());
pub static TEMPLATE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^templates/[a-z][a-z0-9.-]*\.tmpl$").unwrap());
pub static ASSET: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^[a-z][a-z0-9-]*\.(ini|conf|toml|json|yml)$").unwrap());
static SCRIPT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[a-z][a-z0-9-]*\.sh$").unwrap());
static REFERENCE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"(?m)(?:^|\s)(?:source|bash)\s+["']?(\.\.?/[a-zA-Z0-9./_-]+\.sh)"#).unwrap()
});

pub fn require_file(path: &Path) -> Result<()> {
    let meta = path
        .symlink_metadata()
        .with_context(|| path.display().to_string())?;
    ensure!(
        meta.is_file() && meta.len() > 0,
        "expected regular file {}",
        path.display()
    );
    Ok(())
}

pub fn yaml<T: DeserializeOwned>(path: &Path) -> Result<T> {
    // A Value pass rejects duplicate keys before splitting shared and deployment fields.
    let raw = fs::read(path).with_context(|| path.display().to_string())?;
    let value: yaml_serde::Value =
        yaml_serde::from_slice(&raw).with_context(|| path.display().to_string())?;
    yaml_serde::from_value(value).with_context(|| path.display().to_string())
}

fn allowed(path: &str) -> bool {
    if path == ".revision" {
        return true;
    }
    let Some((app, rel)) = path.split_once('/') else {
        return false;
    };
    if !NAME.is_match(app) || path.contains("..") {
        return false;
    }
    if let Some(file) = rel.strip_prefix("scripts/") {
        return SCRIPT.is_match(file);
    }
    if app == "shared" {
        return rel
            .strip_prefix("licenses/")
            .and_then(|p| p.strip_suffix(".txt"))
            .is_some_and(|stem| NAME.is_match(stem));
    }
    if let Some((version, file)) = rel
        .strip_prefix("versions/")
        .and_then(|p| p.split_once('/'))
    {
        return releases::valid_name(version) && ASSET.is_match(file);
    }
    matches!(
        rel,
        "data.yml" | "logo.svg" | "logo.png" | "run.sh" | "README.md" | "README_en.md"
    ) || TEMPLATE.is_match(rel)
}

pub fn validate(root: &Path) -> Result<()> {
    ensure!(root.symlink_metadata()?.is_dir(), "invalid apps directory");
    let mut count = 0;
    let mut total = 0u64;
    for entry in WalkDir::new(root).follow_links(false) {
        let entry = entry?;
        let path = entry.path();
        let relative = path
            .strip_prefix(root)?
            .to_str()
            .context("non-UTF-8 path")?;
        if entry.file_type().is_dir() {
            ensure!(
                fs::read_dir(path)?.next().transpose()?.is_some(),
                "empty directory {relative}"
            );
            continue;
        }
        let name = relative.replace(std::path::MAIN_SEPARATOR, "/");
        ensure!(
            entry.file_type().is_file() && allowed(&name),
            "invalid path {name}"
        );
        let len = entry.metadata()?.len();
        count += 1;
        total += len;
        ensure!(
            count <= 8000 && total <= 60 << 20 && len > 0 && len <= 2 << 20,
            "{name}: empty file or size limit exceeded"
        );
        if name.ends_with(".md") || name.ends_with(".sh") {
            let text = fs::read_to_string(path)?;
            ensure!(!text.trim().is_empty(), "{name}: empty content");
            if name.ends_with(".md") {
                ensure!(
                    text.starts_with("# ") && text.len() >= 60,
                    "{name}: incomplete documentation"
                );
                continue;
            }
            let (app, _) = name
                .split_once('/')
                .context("script outside an application")?;
            for caps in REFERENCE.captures_iter(&text) {
                let script = &caps[1];
                if app == "shared" && script == "./run.sh" {
                    continue;
                }
                ensure!(
                    (script.starts_with("./scripts/") || script.starts_with("../shared/scripts/"))
                        && !script[3..].contains(".."),
                    "{name}: invalid script reference {script}"
                );
                require_file(&root.join(app).join(script))?;
            }
        }
    }
    require_file(&root.join("shared/scripts/common.sh"))
}

pub fn logo(dir: &Path) -> Result<()> {
    let svg = dir.join("logo.svg");
    let png = dir.join("logo.png");
    ensure!(svg.is_file() != png.is_file(), "expected exactly one logo");
    let path = if svg.is_file() { &svg } else { &png };
    ensure!(path.metadata()?.len() <= 256 * 1024, "logo exceeds 256 KiB");
    if path == &png {
        let mut reader = png::Decoder::new(Cursor::new(fs::read(path)?)).read_info()?;
        let info = reader.info();
        ensure!(
            info.width == info.height && (32..=1024).contains(&info.width),
            "invalid PNG dimensions"
        );
        let mut buffer = vec![0; reader.output_buffer_size().context("invalid PNG size")?];
        reader.next_frame(&mut buffer)?;
        reader.finish()?;
        return Ok(());
    }
    let source = fs::read_to_string(path)?;
    let doc = roxmltree::Document::parse(&source)?;
    let root = doc.root_element();
    ensure!(root.tag_name().name() == "svg", "missing SVG root");
    let bounds: Vec<_> = root
        .attribute("viewBox")
        .context("missing viewBox")?
        .split_whitespace()
        .collect();
    ensure!(
        bounds.len() == 4 && bounds[2] == bounds[3],
        "expected a square viewBox"
    );
    let size: f64 = bounds[2].parse()?;
    ensure!(size > 0.0 && size <= 4096.0, "invalid viewBox size");
    for node in doc.descendants().filter(|n| n.is_element()) {
        let tag = node.tag_name().name();
        ensure!(
            matches!(
                tag,
                "svg"
                    | "title"
                    | "desc"
                    | "path"
                    | "g"
                    | "rect"
                    | "circle"
                    | "ellipse"
                    | "line"
                    | "polygon"
                    | "polyline"
                    | "defs"
                    | "clipPath"
                    | "use"
                    | "radialGradient"
                    | "linearGradient"
                    | "stop"
                    | "mask"
            ),
            "unsupported SVG element {tag}"
        );
        for attr in node.attributes() {
            let key = attr.name().to_ascii_lowercase();
            let value = attr.value().trim().to_ascii_lowercase();
            ensure!(
                !key.starts_with("on")
                    && (key != "href" || value.starts_with('#'))
                    && value.split("url(").skip(1).all(|v| v.starts_with('#')),
                "unsupported SVG attribute {key}"
            );
        }
    }
    Ok(())
}
