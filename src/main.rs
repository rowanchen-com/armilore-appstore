// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 Rowan Chen
//! Validate a catalog without executing application hooks.
mod catalog;
mod releases;
mod schema;
mod tree;

use anyhow::Result;
use clap::Parser;
use std::{path::PathBuf, process::ExitCode};

#[derive(Parser)]
#[command(about, version)]
struct Options {
    /// Require compatibility with a specific panel version.
    #[arg(long)]
    panel: Option<String>,

    /// Directory containing the application manifests.
    apps: PathBuf,
}

fn main() -> ExitCode {
    let options = Options::parse();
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
    let count = catalog::validate(&options.apps, panel.as_ref())?;
    println!("Catalog schema v1: {count} applications");
    Ok(())
}
