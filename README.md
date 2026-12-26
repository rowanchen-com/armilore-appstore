<p align="center">
  <a href="https://github.com/rowanchen-com/armilore-appstore">
    <img src=".github/assets/armilore.png" alt="Armilore App Store" width="84" />
  </a>
</p>

<h1 align="center">Armilore App Store</h1>

<p align="center">
  Official application catalog, offline schema validator, and prebuilt runtime workflows for Armilore.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/rowanchen-com/armilore-appstore?color=2563eb&style=flat-square" alt="License: MIT" /></a>
  <a href="https://github.com/rowanchen-com/armilore-appstore/releases"><img src="https://img.shields.io/github/v/release/rowanchen-com/armilore-appstore?include_prereleases&color=0ea5e9&style=flat-square" alt="Release" /></a>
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

`armilore-appstore` maintains the application definitions, lifecycle scripts, web-server templates, and precompiled build pipelines used by **[Armilore](https://github.com/rowanchen-com/armilore)**. Installing the catalog only installs package metadata and scripts; no services are installed until explicitly requested by the operator.

- **Single Product, Optional Modes**: Multi-mode packages (such as `nginx` and `php`) live in one directory and appear as one card in the panel, declaring a default `deployment` and optional `alternatives` (`standalone` or `system`).
- **Standardized Metadata**: Every package uses `data.yml` (`Schema v1`), `run.sh`, one `logo.svg` or `logo.png`, `README.md`, and `README_en.md`. Container applications include Compose templates and bind-mount definitions.
- **Offline Verification**: Both `package.sh` and CI invoke `cmd/catalogcheck` to validate directory layout, SVG and PNG icon constraints, SemVer compatibility, dependency/conflict graphs, templates, Compose services, and shell syntax before bundling.

---

## Included Packages

| Category | Packages | Deployment Modes | Notes |
|---|---|---|---|
| **Web Server** | `nginx` | `standalone`, `system` | Standalone prebuilt Nginx (`<root>/server/nginx`) or Debian/Ubuntu system Nginx (with optional ModSecurity + OWASP CRS) |
| **Runtimes** | `php` | `standalone`, `system` | Standalone multi-version PHP-FPM (`8.3`–`8.6`, PIE extension installer) or system PHP-FPM discovery |
| **Runtimes** | `node`, `python`, `golang` | `system` | System runtime management |
| **Databases** | `postgresql`, `mysql`, `mariadb`, `redis` | `system` | Database and account inventory views, single-database backup/restore, Redis inspection & RDB export |
| **Containers** | `docker`, `dbx` | `system`, `container` | Docker Engine provider and `dbx` Compose application under `<root>/docker/apps/dbx/` |
| **SSL & Firewall** | `certbot`, `iptables`, `ufw` | `system` | Certbot HTTP-01 client and optional Debian/Ubuntu firewall packages |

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
    ├── data.yml                    # Schema v1 manifest (metadata, compatibility, lifecycle, actions, driver)
    ├── logo.svg                    # Square SVG or logo.png (32–1024 px for PNG, <= 256 KiB)
    ├── run.sh                      # Single executable entrypoint (dispatches via ARMILORE_DEPLOYMENT)
    ├── README.md                   # Chinese guide rendered in the panel drawer
    ├── README_en.md                # English guide rendered in the panel drawer
    ├── scripts/                    # Optional package-private scripts (standalone.sh, system.sh, etc.)
    ├── templates/                  # Optional Go text/template config files (e.g. site.conf.tmpl)
    └── versions/                   # Optional concrete version assets (e.g. php 8.3–8.6, dbx 0.6.83, nginx 1.28.0)
        └── <version>/
            ├── data.yml            # Version metadata, files list & optional release_tag
            └── <asset>             # php.ini / docker-compose.yml / config asset
```

### Validation, Packaging & Tests

Building or validating requires Go (matching `go.mod`), `bash`, and `tar` on the build host (target servers installing release bundles do not require Go):

```bash
# Validate catalog against Schema v1 and panel version 0.0.1
go run ./cmd/catalogcheck -panel 0.0.1 ./apps

# Package catalog -> dist/store.tar.gz
bash package.sh

# Package and sign with Ed25519 -> dist/store.tar.gz + store.sig + store.pub
bash package.sh /absolute/path/to/ed25519.pem

# Run shell recovery tests with local test doubles
bash tests/container.sh
bash tests/deployment.sh
```

---

## Build Workflows (GitHub Actions)

Standalone binaries are compiled inside a Debian 11 (`glibc 2.31`) container for native `amd64` and `arm64`, bundling non-core shared libraries with `patchelf` (`RPATH=$ORIGIN/../lib`).

| Workflow | Release Tag | Artifacts |
|---|---|---|
| [.github/workflows/build-nginx.yml](.github/workflows/build-nginx.yml) | `pkg-nginx` | Standalone Nginx (`OpenSSL 3`, `HTTP/3`, `Brotli`, `Zstd`, `headers-more`), `VERSION`, `SHA256SUMS.txt` |
| [.github/workflows/build-php.yml](.github/workflows/build-php.yml) | `pkg-php-{8.3,8.4,8.5,8.6}` | Standalone PHP-FPM/CLI (with `phpize`, `php-config`, `include/` for PIE), `VERSION`, `SHA256SUMS.txt` |
| [.github/workflows/release.yml](.github/workflows/release.yml) | `v*` (e.g. `v0.0.1`) | `store.tar.gz`, `SHA256SUMS.txt` (plus optional `store.sig` and `store.pub`) |

---

## License

[MIT License](LICENSE) · Copyright © 2026 Rowan Chen.
