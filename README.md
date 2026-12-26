<h1 align="center">Armilore App Store</h1>

<p align="center">
  Official lightweight application catalog and offline schema validator for Armilore.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/rowanchen-com/armilore-appstore?color=2563eb&style=flat-square" alt="License: MIT" /></a>
  <a href="https://github.com/rowanchen-com/armilore-appstore/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/rowanchen-com/armilore-appstore/ci.yml?branch=main&label=Catalog%20CI&style=flat-square" alt="Catalog CI" /></a>
  <img src="https://img.shields.io/badge/Schema-v1-475569?style=flat-square" alt="Catalog Schema v1" />
  <img src="https://img.shields.io/badge/Arch-amd64%20%7C%20arm64-475569?style=flat-square" alt="Linux amd64 | arm64" />
</p>

<p align="center">
  <a href="README.md"><img alt="English" src="https://img.shields.io/badge/English-2563eb?style=for-the-badge" /></a>
  <a href="README_zh.md"><img alt="简体中文" src="https://img.shields.io/badge/简体中文-e2e8f0?style=for-the-badge" /></a>
</p>

---

## Overview

`armilore-appstore` supplies manifests, configuration defaults and lifecycle scripts for [Armilore](https://github.com/rowanchen-com/armilore). The panel renders site configurations in Rust. [armilore-packages](https://github.com/rowanchen-com/armilore-packages) builds and hosts precompiled binaries using the same source recipes as local installations.

- **Single Product, Optional Modes**: Multi-mode packages (such as `nginx` and `php`) live in one directory and appear as one card in the panel, declaring a default `deployment` and optional `alternatives` (`standalone` or `system`).
- **Standardized Metadata**: Every package uses `data.yml` (`Schema v1`), `run.sh`, one `logo.svg` or `logo.png`, `README.md`, and `README_en.md`. Container applications include Compose templates and bind-mount definitions.
- **Offline verification**. The Rust tool `catalogcheck` validates package layout, script references, defaults, icons, compatibility, dependencies, conflicts and Compose services. `package.sh` checks shell syntax before bundling.
- **Offline catalog**. Successful pushes and manual runs on `main` keep a commit-specific [Actions artifact](https://github.com/rowanchen-com/armilore-appstore/actions/workflows/ci.yml) for 14 days. Extract it and run `sha256sum -c store.tar.gz.sha256`. Use `--appstore /path/to/store.tar.gz` with the panel installer. The archive is unsigned. This repository does not publish runtime binaries or create Releases.

---

## Included Packages

| Category | Packages | Deployment Modes | Versions & Notes |
|---|---|---|---|
| **Web server** | `nginx` | `standalone`, `system` | Build locally, use a prebuilt release or manage a system service |
| **Runtimes** | `php` | `standalone`, `system` | `8.2.37`, `8.3.38`, `8.4.29` (default), `8.5.14`, `8.6.1` — Multi-version standalone PHP-FPM + official PIE installer |
| **Databases** | `mysql` | `standalone`, `system` | 8.4.13 by default. Standalone versions also include 8.0.46 and 9.7.4 |
| **Databases** | `mariadb`, `percona` | `standalone` | Prefer Armilore releases on Ubuntu 24.04, compile if absent |
| **Databases** | `postgresql` | `standalone` | Meson build with optional extensions and per-database restore |
| **Caches** | `redis`, `valkey`, `memcached` | `standalone` | Source builds with local access |
| **Databases and search** | `mongodb`, `clickhouse`, `opensearch`, `elasticsearch` | `standalone` | Verified upstream archives selected by platform |
| **Databases** | `mysql-docker` | `container` | `8.4.13` (default), `8.0.46` — Multi-instance MySQL containers under `<root>/docker/apps/mysql-docker/` |
| **Containers** | `dbx` | `container` | `0.6.85` (default) — Web database management client under `<root>/docker/apps/dbx/` |

---

## Host Directory Mapping

Package manifests use `${ARMILORE_ROOT}` (default `/opt/armilore`), expanded dynamically by the panel:

```text
/opt/armilore/
├── panel/          # Panel core (armilore, conf/, data/, appstore/, tmp/, tools/pie, logs/)
├── server/         # Standalone native services (nginx/, php/<version>/, acme/, htpasswd/)
├── docker/         # Docker workloads (apps/<id>/ and compose/<name>/)
├── sites/          # Website document roots
└── backup/         # Backup archives
```

---

## Package Structure (`Schema v1`)

```text
apps/
├── shared/
│   ├── scripts/                    # common.sh, deploy.sh, container.sh, sql.sh
│   └── licenses/                   # Third-party asset licenses (e.g. devicon.txt)
└── <id>/                           # Lowercase identifier matching data.yml id
    ├── data.yml                    # Schema v1 metadata, compatibility, lifecycle and actions
    ├── logo.svg                    # Square SVG or logo.png (32–1024 px for PNG, <= 256 KiB)
    ├── run.sh                      # Single executable entrypoint (dispatches via ARMILORE_DEPLOYMENT)
    ├── README.md                   # Chinese guide rendered in the panel drawer
    ├── README_en.md                # English guide rendered in the panel drawer
    ├── scripts/                    # Optional package-private scripts (standalone.sh, system.sh, etc.)
    ├── defaults/                   # Optional configuration shared across releases
    └── versions/                   # One directory per release
        └── <version>/
            ├── data.yml            # Version metadata, files list & optional release_tag
            └── <asset>             # Version override, sources.ini or docker-compose.yml
```

Use literal paths for helper scripts so `catalogcheck` can trace them from `run.sh`. Packages with the `web_server` capability provide `test` and `reload` actions for each deployment.

Use `install_default php.ini "$version" "$destination"` from the application directory to seed a configuration. The helper prefers `versions/<version>/php.ini` over `defaults/php.ini` and preserves an existing destination. Only add a version override when it differs from the default. List the override in that version’s `files` array. Keep source digests and Compose definitions version-specific.

### Validation, Packaging & Tests

The build host needs Rust 1.89 or newer, Cargo, Bash and tar. Cargo uses `Cargo.lock` and may fetch dependencies on first build. Validation itself is offline. Installing a published runtime on a server does not require a Rust toolchain.

```bash
# Validate catalog against Schema v1 and panel version 0.0.1
cargo run --locked --quiet -- --panel 0.0.1 ./apps

# Package catalog -> dist/store.tar.gz
bash package.sh

# Package and sign with Ed25519 -> dist/store.tar.gz + store.sig + store.pub
bash package.sh /absolute/path/to/ed25519.pem

# Run shell recovery tests with local test doubles
bash tests/container.sh
bash tests/deployment.sh
```

---

## Prebuilt Runtime Binaries

[armilore-appstore](https://github.com/rowanchen-com/armilore-appstore) supplies manifests, build recipes and lifecycle scripts. Nginx and PHP default to a local source build. [armilore-packages](https://github.com/rowanchen-com/armilore-packages) provides optional prebuilt releases. Database installation uses source builds, preferred prebuilt releases or upstream archives according to the engine.

The version directory pins source builds with `source_sha256` and upstream binary downloads with `sources.ini`. Native services use systemd. Source builds install dependencies. Upgrades stage the new runtime before stopping stateful services for a data snapshot. Request a backup to retain a separate archive. Protect exported data and configuration as credentials.

```bash
cargo run --locked --quiet -- --matrix nginx --require-source --select default apps
cargo run --locked --quiet -- --matrix php --require-source --select all apps
```

The installer verifies the requested filename and SHA-256 against the release's `SHA256SUMS.txt` before extracting the archive, then checks the embedded version and runtime. PHP downloads PIE only when installing extensions.

To override the public GitHub repository or use a trusted HTTPS URL prefix, configure the **panel service environment** with `systemctl edit armilore.service` and restart the service. Installer shell variables do not persist automatically. Omit unused lines.

```ini
[Service]
Environment="ARMILORE_PACKAGES_REPO=rowanchen-com/armilore-packages"
Environment="ARMILORE_MIRROR=https://mirror.example"
```

The mirror receives the full URL as a path, such as `https://mirror.example/https://github.com/...`. It also handles PIE downloads. The app catalog's Git remote stays independent.

---

## License

[MIT License](LICENSE) · Copyright © 2026 Rowan Chen.
