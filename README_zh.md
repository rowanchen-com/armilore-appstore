<h1 align="center">Armilore App Store</h1>

<p align="center">
  Armilore 官方轻量应用商店目录与离线校验仓库。
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/rowanchen-com/armilore-appstore?color=2563eb&style=flat-square" alt="License: MIT" /></a>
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

`armilore-appstore` 维护 [Armilore](https://github.com/rowanchen-com/armilore) 的应用清单、默认配置和生命周期脚本。面板用 Rust 生成站点配置。[armilore-packages](https://github.com/rowanchen-com/armilore-packages) 负责构建和托管预编译包，与主机本地编译共用同一套构建脚本。

- **单产品多部署模式**：支持多种部署方式的应用（如 `nginx`、`php`）共用同一个目录与卡片，在 `data.yml` 中声明默认 `deployment` 与可选 `alternatives`（`standalone` 独立安装或 `system` 系统软件包）。
- **统一包格式**：所有应用统一采用 `data.yml`（`Schema v1`）、`run.sh`、`logo.svg` 或 `logo.png` 二选一、`README.md` 与 `README_en.md`，容器应用同时包含 Compose 编排模板与宿主机目录映射声明。
- **离线校验**。本地打包和 GitHub CI 共用 Rust 工具 `catalogcheck`，检查目录结构、脚本引用、默认配置、图标、版本兼容性、依赖与冲突、Compose 服务。`package.sh` 还会在打包前检查 Shell 语法。
- **离线下载**。推送到 `main` 或在该分支手动运行校验，成功后可在 [Actions](https://github.com/rowanchen-com/armilore-appstore/actions/workflows/ci.yml) 下载对应提交的离线包，保留 14 天。解压后执行 `sha256sum -c store.tar.gz.sha256`，再给面板安装器传入 `--appstore /路径/store.tar.gz`。该归档未签名。商店仓库不发布运行时二进制或 Release。

---

## 收录应用分类

| 分类 | 应用包 | 部署模式 | 版本与说明 |
|---|---|---|---|
| **Web 服务** | `nginx` | `standalone`、`system` | 本机编译、预编译或系统服务 |
| **运行环境** | `php` | `standalone`、`system` | `8.2.37`、`8.3.38`、`8.4.29`（默认）、`8.5.14`、`8.6.1` — 多版本独立 PHP-FPM + 官方 PIE 扩展管理器 |
| **数据库** | `mysql` | `standalone`、`system` | 默认 8.4.13，独立版可选 8.0.46 和 9.7.4 |
| **数据库** | `mariadb`、`percona` | `standalone` | Ubuntu 24.04 优先 Armilore 制品，缺包时本机编译 |
| **数据库** | `postgresql` | `standalone` | Meson 构建，支持选装扩展和单库恢复 |
| **缓存** | `redis`、`valkey`、`memcached` | `standalone` | 本机编译，默认监听回环地址 |
| **数据库与搜索** | `mongodb`、`clickhouse`、`opensearch`、`elasticsearch` | `standalone` | 按平台下载版本目录中固定的上游制品 |
| **数据库** | `mysql-docker` | `container` | `8.4.13`（默认）、`8.0.46` — 多实例 MySQL 容器部署（`<根目录>/docker/apps/mysql-docker/`） |
| **容器** | `dbx` | `container` | `0.6.85`（默认）— 现代化 Web 数据库管理客户端（`<根目录>/docker/apps/dbx/`） |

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
    ├── data.yml                    # Schema v1 主清单（元数据、兼容性、生命周期和操作）
    ├── logo.svg                    # 正方形 SVG 或 logo.png（PNG 为 32–1024 px，均不超过 256 KiB）
    ├── run.sh                      # 唯一执行入口（多部署应用按 ARMILORE_DEPLOYMENT 分发）
    ├── README.md                   # 中文使用说明（面板抽屉内直接读取展示）
    ├── README_en.md                # 英文使用说明（面板抽屉内直接读取展示）
    ├── scripts/                    # 可选，应用私有脚本（standalone.sh、system.sh 等）
    ├── defaults/                   # 可选，各版本共用的默认配置
    └── versions/                   # 每个版本一个目录
        └── <version>/
            ├── data.yml            # 版本元数据、files 列表及可选 release_tag
            └── <asset>             # 版本覆盖文件、sources.ini 或 docker-compose.yml
```

辅助脚本使用明确的相对路径，便于 `catalogcheck` 从 `run.sh` 追踪引用。提供 `web_server` 能力的应用必须为每种部署方式提供 `test` 和 `reload` 操作。

在应用目录中调用 `install_default php.ini "$version" "$destination"` 即可初始化配置。它优先读取 `versions/<version>/php.ini`，缺省时使用 `defaults/php.ini`，并保留已存在的目标文件。仅在某一版本需要不同配置时添加同名覆盖文件，并在该版本的 `files` 列表中声明。源码校验值和 Compose 编排仍按版本独立维护。

### 校验、打包与测试

构建机需要 Rust 1.89 或更高版本、Cargo、Bash 和 tar。校验器依赖由 `Cargo.lock` 锁定。首次构建需要下载依赖，校验清单本身不访问网络。已部署面板安装运行时无需 Rust 工具链。

```bash
# 按 Schema v1 与面板版本 0.0.1 离线校验商店目录
cargo run --locked --quiet -- --panel 0.0.1 ./apps

# 打包未签名商店归档 -> dist/store.tar.gz
bash package.sh

# 打包并使用 Ed25519 私钥签名 -> dist/store.tar.gz + store.sig + store.pub
bash package.sh /absolute/path/to/ed25519.pem

# 运行容器与部署回滚测试脚本
bash tests/container.sh
bash tests/deployment.sh
```

---

## 预编译运行时分发

[armilore-appstore](https://github.com/rowanchen-com/armilore-appstore) 提供清单、编译配方和生命周期脚本。Nginx 和 PHP 默认在本机编译，也可从 [armilore-packages](https://github.com/rowanchen-com/armilore-packages) 下载预编译包。数据库按引擎使用本机编译、预编译优先或上游二进制安装。

源码的 `source_sha256` 和上游二进制的 `sources.ini` 位于各自版本目录。原生服务使用 systemd。编译会安装依赖。升级先暂存新程序，再为有状态服务停机复制数据。勾选升级备份时另存持久归档。配置、快照和导出文件可能包含凭据。

```bash
cargo run --locked --quiet -- --matrix nginx --require-source --select default apps
cargo run --locked --quiet -- --matrix php --require-source --select all apps
```

安装脚本按文件名查找 Release 中的 `SHA256SUMS.txt` 条目，校验通过后才解压，并检查包内版本与可执行程序。PHP 仅在安装扩展时按需下载 PIE。

如需更换公开的 GitHub 制品仓库或使用可信 HTTPS 镜像，可用 `systemctl edit armilore.service` 配置**面板服务的环境变量**，保存后重启该服务。只保留需要的配置行。安装面板时在终端设置的变量不会自动传入长期运行的服务。

```ini
[Service]
Environment="ARMILORE_PACKAGES_REPO=rowanchen-com/armilore-packages"
Environment="ARMILORE_MIRROR=https://mirror.example"
```

镜像按 `https://mirror.example/https://github.com/...` 格式接收完整原始地址，也用于下载 PIE。商店的 Git 同步地址独立配置。

---

## 开源协议

[MIT License](LICENSE) · Copyright © 2026 Rowan Chen.
