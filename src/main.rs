//! Validate a catalog without executing application hooks. Matrix output is JSON only.
mod catalog;
mod releases;
mod schema;
mod tree;

use anyhow::{Context, Result, ensure};
use clap::Parser;
use std::{path::PathBuf, process::ExitCode};

#[derive(Parser)]
#[command(about, version)]
struct Options {
    /// Require compatibility with a specific panel version.
    #[arg(long)]
    panel: Option<String>,

    /// Output the build matrix for this standalone application.
    #[arg(long)]
    matrix: Option<String>,

    /// All releases, the default, or one declared version.
    #[arg(long, default_value = "all")]
    select: String,

    /// Require an exact source version and a pinned SHA-256 for each build.
    #[arg(long, requires = "matrix")]
    require_source: bool,

    /// Directory containing the application manifests.
    apps: PathBuf,
}

fn main() -> ExitCode {
    // Accept the previous single-dash CLI syntax for existing release automation.
    let options = Options::parse_from(std::env::args_os().map(|arg| match arg.to_str() {
        Some("-panel" | "-matrix" | "-select" | "-require-source") => {
            format!("-{}", arg.to_string_lossy()).into()
        }
        _ => arg,
    }));
    match run(options) {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("catalog: {err:#}");
            ExitCode::FAILURE
        }
    }
}

fn run(options: Options) -> Result<()> {
    let panel = options
        .panel
        .as_deref()
        .filter(|s| !s.is_empty())
        .map(catalog::panel_version)
        .transpose()?;
    let products = catalog::validate(&options.apps, panel.as_ref())?;
    if let Some(id) = options.matrix {
        let product = products
            .iter()
            .find(|p| p.id == id)
            .with_context(|| format!("unknown application {id}"))?;
        ensure!(
            product.targets[0].deployment == "standalone",
            "{id} is not standalone"
        );
        let matrix = product
            .releases
            .matrix(&options.select, options.require_source)?;
        println!("{}", serde_json::to_string(&matrix)?);
    } else {
        ensure!(options.select == "all", "--select requires --matrix");
        let targets: usize = products.iter().map(|p| p.targets.len()).sum();
        println!(
            "Catalog schema v1: {} applications, {targets} deployment targets",
            products.len()
        );
    }
    Ok(())
}
