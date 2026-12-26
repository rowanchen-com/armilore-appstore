<p align="center">
  <a href="https://github.com/rowanchen-com/armilore-appstore">
    <img src=".github/assets/armilore.png" alt="Armilore App Store" width="84" />
  </a>
</p>

<h1 align="center">Armilore App Store</h1>

<p align="center">
  Armilore 官方应用商店目录、离线校验工具与预编译运行时构建仓库。
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/rowanchen-com/armilore-appstore?color=2563eb&style=flat-square" alt="License: MIT" /></a>
  <a href="https://github.com/rowanchen-com/armilore-appstore/releases"><img src="https://img.shields.io/github/v/release/rowanchen-com/armilore-appstore?include_prereleases&color=0ea5e9&style=flat-square" alt="Release" /></a>
  <a href="https://github.com/rowanchen-com/armilore-appstore/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/rowanchen-com/armilore-appstore/ci.yml?branch=main&label=Catalog%20CI&style=flat-square" alt="Catalog CI" /></a>
  <img src="https://img.shields.io/badge/Schema-v1-475569?style=flat-square" alt="Catalog Schema v1" />
  <img src="https://img.shields.io/badge/Arch-amd64%20%7C%20arm64-475569?style=flat-square" alt="Linux amd64 | arm64" />
</p>

<p align="center">
  <a href="README.md"><img alt="English" src="https://img.shields.io/badge/English-e2e8f0?style=for-the-badge" /></a>
  <a href="README_zh.md"><img alt="简体中文" src="https://img.shields.io/badge/简体中文-2563eb?style=for-the-badge" /></a>
</p>

---

## 简介

`armilore-appstore` 维护 **[Armilore](https://github.com/rowanchen-com/armilore)** 面板使用的应用清单、生命周期脚本、Web 引擎模板以及预编译运行时构建流水线。安装商店目录包仅同步清单与脚本，不会在用户确认前自动安装任何服务。

- **单产品多部署模式**：支持多种部署方式的应用（如 `nginx`、`php`）共用同一个目录与卡片，在 `data.yml` 中声明默认 `deployment` 与可选 `alternatives`（`standalone` 独立安装或 `system` 系统软件包）。
- **统一包格式**：所有应用统一采用 `data.yml`（`Schema v1`）、`run.sh`、`logo.svg` 或 `logo.png` 二选一、`README.md` 与 `README_en.md`，容器应用同时包含 Compose 编排模板与宿主机目录映射声明。
- **离线强校验**：本地打包（`package.sh`）与 GitHub CI 共用 `cmd/catalogcheck`，发布前统一检查目录规则、SVG 与 PNG 图标规范、SemVer 兼容性、依赖/冲突图、模板文件、Compose 服务结构与 Shell 语法。

---

## 收录应用分类

| 分类 | 应用包 | 部署模式 | 说明 |
|---|---|---|---|
| **Web 服务** | `nginx` | `standalone`、`system` | 独立预编译 Nginx（`<根目录>/server/nginx`）或 Debian/Ubuntu 系统 Nginx（可选 ModSecurity + OWASP CRS） |
| **运行环境** | `php` | `standalone`、`system` | 独立多版本 PHP-FPM（`8.3`–`8.6`，支持 PIE 扩展管理）或接入系统 PHP-FPM |
| **运行环境** | `node`、`python`、`golang` | `system` | 系统语言运行环境管理 |
| **数据库** | `postgresql`、`mysql`、`mariadb`、`redis` | `system` | 数据库与账号资源视图、单库备份恢复、Redis 巡检与 RDB 导出 |
| **容器** | `docker`、`dbx` | `system`、`container` | Docker 引擎提供者与 `dbx` 容器应用（挂载至 `<根目录>/docker/apps/dbx/`） |
| **证书与防火墙** | `certbot`、`iptables`、`ufw` | `system` | Certbot HTTP-01 客户端与可选 Debian/Ubuntu 防火墙软件包 |

---

## 宿主机目录映射

清单路径通过 `${ARMILORE_ROOT}`（默认 `/opt/armilore`）声明，由面板运行时按当前安装根目录动态展开：

```text
/opt/armilore/
├── panel/          # 面板本体（armilore、conf/、data/、appstore/、tmp/、tools/pie、logs/）
├── server/         # 独立原生服务（nginx/、php/<版本>/、acme/、htpasswd/）
├── docker/         # Docker 工作负载（apps/<id>/ 与 compose/<项目>/）
├── sites/          # 网站根目录
└── backup/         # 备份归档目录
```

---

## 应用包规范（`Schema v1`）

```text
apps/
├── shared/
│   ├── scripts/                    # common.sh、deploy.sh、container.sh、sql.sh
│   └── licenses/                   # 第三方资源许可文件（如 devicon.txt）
└── <id>/                           # 小写应用标识，与 data.yml 中的 id 一致
    ├── data.yml                    # Schema v1 主清单（元数据、兼容性、生命周期、操作与驱动）
    ├── logo.svg                    # 正方形 SVG 或 logo.png（PNG 为 32–1024 px，均不超过 256 KiB）
    ├── run.sh                      # 唯一执行入口（多部署应用按 ARMILORE_DEPLOYMENT 分发）
    ├── README.md                   # 中文使用说明（面板抽屉内直接读取展示）
    ├── README_en.md                # 英文使用说明（面板抽屉内直接读取展示）
    ├── scripts/                    # 可选，应用私有脚本（standalone.sh、system.sh 等）
    ├── templates/                  # 可选，Go text/template 模板（如 site.conf.tmpl）
    └── versions/                   # 可选，具体版本目录（如 php 8.3–8.6、dbx 0.6.83、nginx 1.28.0）
        └── <version>/
            ├── data.yml            # 版本元数据、files 列表及可选 release_tag
            └── <asset>             # php.ini / docker-compose.yml / 配置文件
```

### 校验、打包与测试

构建机需要 Go（匹配 `go.mod`）、`bash` 与 `tar`（目标 Linux 服务器安装已发布归档不依赖 Go）：

```bash
# 按 Schema v1 与面板版本 0.0.1 离线校验商店目录
go run ./cmd/catalogcheck -panel 0.0.1 ./apps

# 打包未签名商店归档 -> dist/store.tar.gz
bash package.sh

# 打包并使用 Ed25519 私钥签名 -> dist/store.tar.gz + store.sig + store.pub
bash package.sh /absolute/path/to/ed25519.pem

# 运行容器与部署回滚测试脚本
bash tests/container.sh
bash tests/deployment.sh
```

---

## 构建流水线（GitHub Actions）

独立预编译产物在 Debian 11（`glibc 2.31`）基线容器内分别构建原生 `amd64` 与 `arm64` 归档，并通过 `patchelf`（`RPATH=$ORIGIN/../lib`）打包非核心共享库依赖。

| 工作流 | Release 标签 | 产物内容 |
|---|---|---|
| [.github/workflows/build-nginx.yml](.github/workflows/build-nginx.yml) | `pkg-nginx` | 独立 Nginx（`OpenSSL 3`、`HTTP/3`、`Brotli`、`Zstd`、`headers-more`）、`VERSION`、`SHA256SUMS.txt` |
| [.github/workflows/build-php.yml](.github/workflows/build-php.yml) | `pkg-php-{8.3,8.4,8.5,8.6}` | 独立 PHP-FPM/CLI（保留 `phpize`、`php-config`、`include/` 供 PIE 使用）、`VERSION`、`SHA256SUMS.txt` |
| [.github/workflows/release.yml](.github/workflows/release.yml) | `v*`（如 `v0.0.1`） | `store.tar.gz`、`SHA256SUMS.txt`（可选 `store.sig`、`store.pub`） |

---

## 开源协议

[MIT License](LICENSE) · Copyright © 2026 Rowan Chen.
