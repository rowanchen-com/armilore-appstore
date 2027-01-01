<h1 align="center">Armilore App Store</h1>

<p align="center">
  Official lightweight application catalog and offline schema validator for Armilore.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/rowanchen-com/armilore-appstore?color=2563eb&style=flat-square" alt="AGPL-3.0-only" /></a>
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

`armilore-appstore` supplies manifests, configuration defaults and lifecycle scripts for [Armilore](https://github.com/rowanchen-com/armilore). The panel renders site configurations in Rust. [armilore-packages](https://github.com/rowanchen-com/armilore-packages) builds and hosts precompiled binaries using the same dependency lists and recipes as local installations.

Supported hosts (amd64 and arm64) include Debian 12/13, Ubuntu 22.04/24.04/26.04 LTS, Rocky Linux 9/10, AlmaLinux 9/10 and OpenCloudOS 9. New Nginx, PHP, MySQL, MariaDB and Percona packages are built on AlmaLinux 9 and require glibc 2.34 or later. SQL automatic mode falls back to a source build when a compatible archive is missing. Rebuild both SQL architectures before switching the live catalog. See [MongoDB](apps/mongodb/README.md) for its platform list.

For PHP source builds and extensions, the recipes use EPEL on Rocky Linux and AlmaLinux, or EPOL on OpenCloudOS 9. They install the extra repository package if it is missing. CRB is enabled only for the dependency transaction on Rocky Linux and AlmaLinux.

Use `compatibility.platforms` for specific releases such as `{ id: debian, series: "12", arch: amd64 }`. A `min_version` applies only within the named series. For a select field in `install` or `upgrade`, map options to releases with `option_platforms`. Leave at least one option unrestricted. If a default is unavailable, the panel selects the first available option.

Declare installation fields and writable settings in each app’s `data.yml`. `workbench.tuning` selects `apps/shared/tuning/<name>.yml` for groups, translations and presets. Use `suggest: workbench/extensions` to share the extension list between installation and management. Compose templates live in `apps/shared/compose.yml`. Keep English and Simplified Chinese labels as the required baseline. Additional locale labels are optional and use the same schema. All locales share the same Compose YAML.

Use `directive`, `terminated`, `ini`, `section_ini` or `quoted` for setting formats. `workbench.config_check` selects `test` or `test-reload`. The panel runs these actions from the installed package with `ARMILORE_WORKBENCH=1` and restores the previous files on failure. A package that lists extensions must support `modules`. Its workbench output starts with `extensions-v1`, followed by one tab-separated row per loaded module with the unique slug, display name and origin (`core`, `managed` or `external`).

Native `database.sql` packages define database columns in `inventory.columns` and account columns in `inventory.account_columns`. Start with `database` and `user` respectively. The tab-separated output of `inventory` and `inventory_accounts` must follow the declared column order. Single-database restores require `database` and `target_mode`. The default, `existing`, requires an empty database. The `create` option rejects an existing name and keeps the new database if import fails.

Declare `restore.archive` as a required text field. Start its filename `pattern` with `<package-id>-` or `<package-id>-db-` for single-database dumps. SQL dumps carry `-sha256` before the extension. Keep the matching `.sha256` file with every archive.

- Each package includes `data.yml` (schema v1), `run.sh`, one logo (`logo.svg` or `logo.png`), an English `README.md` and a Simplified Chinese `README_zh.md`. Labels must provide `en` and `zh-CN`; other valid locales may be added when they are maintained. Container applications include Compose templates and bind-mount definitions.
- **Offline verification**. The Rust tool `catalogcheck` validates package layout, script references, defaults, icons, compatibility, dependencies, conflicts and Compose services. `package.sh` checks shell syntax before bundling.
- **Offline catalog**. Run [Validate Catalog](https://github.com/rowanchen-com/armilore-appstore/actions/workflows/ci.yml) manually on `main` to generate an offline archive for the selected commit. Successful runs keep the archive for 14 days. Extract it and run `sha256sum -c store.tar.gz.sha256`. Use `--appstore /path/to/store.tar.gz` with the panel installer. The archive is unsigned. This repository does not publish runtime binaries or create Releases.

---

## Included Packages

| Category | Packages | Deployment Modes | Versions & Notes |
|---|---|---|---|
| **Web server** | `nginx` | `standalone` | Build locally by default, with optional prebuilt packages |
| **Runtimes** | `php` | `standalone` | `8.2.37`, `8.3.38`, `8.4.29` (default), `8.5.14`, `8.6.1` — Multi-version standalone PHP-FPM + official PIE installer |
| **Databases** | `mysql` | `standalone` | 8.4.13 by default. Standalone versions also include 8.0.46 and 9.7.4 |
| **Databases** | `mariadb`, `percona` | `standalone` | Prefer portable Armilore packages, compile if absent |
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
    ├── run.sh                      # Single executable entrypoint
    ├── README.md                   # Default English guide
    ├── README_zh.md                # Simplified Chinese guide
    ├── README_<locale>.md          # Optional local guides (e.g. ja, ko, de, fr, ru, vi, zh-TW)
    ├── scripts/                    # Optional package-private scripts (e.g. install.sh, pools.sh)
    ├── defaults/                   # Optional configuration shared across releases
    └── versions/                   # One directory per release
        └── <version>/
            ├── data.yml            # Version metadata and asset list
            └── <asset>             # Version override, sources.ini or docker-compose.yml
```

Use literal paths for helper scripts so `catalogcheck` can trace them from `run.sh`. Each application declares one deployment.

Standalone services that use Nginx configuration declare `web.nginx` or `web.openresty` and provide `test` and `reload` actions. Set one service unit, `config_check: test-reload`, the main configuration path and the error log path in `workbench`. The installation prefix under `${ARMILORE_ROOT}/server/<app ID>/` contains `sbin/nginx`, `conf/nginx.conf`, `conf/sites-available` and `conf/sites-enabled`. Include the enabled sites in the main configuration. PHP sites also require `conf/fastcgi_params`.

Use `install_default php.ini "$version" "$destination"` from the application directory to seed a configuration. The helper prefers `versions/<version>/php.ini` over `defaults/php.ini` and preserves an existing destination. Only add a version override when it differs from the default. List the override in that version’s `files` array. Keep source digests and Compose definitions version-specific.

Set the recommended release once in `apps/<id>/data.yml` using `version`. It must match a directory under `versions/`. The installer and the `default` build both use this value. For containers, `ARMILORE_APP_VERSION` selects the template directory and `ARG_TAG` selects the image tag. The `detect` action reports local status and version, separated by a tab. The panel checks available upgrades against the catalog.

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

Armilore App Store © 2026 Rowan Chen. The original manifests, recipes, scripts and validator are licensed under the [GNU AGPL v3 only](LICENSE). See the [notices](apps/shared/licenses/) for attribution and third-party icons. Applications and images installed through the store retain their own licenses.
