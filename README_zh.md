<h1 align="center">Armilore App Store</h1>

<p align="center">
  Armilore 官方轻量应用商店目录与离线校验仓库。
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/rowanchen-com/armilore-appstore?color=2563eb&style=flat-square" alt="AGPL-3.0-only" /></a>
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

`armilore-appstore` 维护 [Armilore](https://github.com/rowanchen-com/armilore) 的应用清单、默认配置和生命周期脚本。面板用 Rust 生成站点配置。[armilore-packages](https://github.com/rowanchen-com/armilore-packages) 负责构建和托管预编译包，与主机本地编译共用依赖清单和构建脚本。

支持 Debian 12/13、Ubuntu 22.04/24.04/26.04 LTS、Rocky Linux 9/10、AlmaLinux 9/10 和 OpenCloudOS 9，架构为 amd64 或 arm64。Nginx、PHP、MySQL、MariaDB 和 Percona 的新预编译包均基于 AlmaLinux 9，要求 glibc 2.34 及以上版本。SQL 自动模式在缺少兼容包时回退到源码编译。切换线上商店前应先重建两种架构的 SQL 包。MongoDB 的可用平台见[应用说明](apps/mongodb/README_zh.md)。

在 Rocky Linux、AlmaLinux 上编译 PHP 或安装扩展需要 EPEL，在 OpenCloudOS 9 上使用 EPOL。缺少扩展仓库时，配方会安装对应的仓库软件包。Rocky Linux 和 AlmaLinux 仅在安装依赖时临时启用 CRB。

在 `compatibility.platforms` 中填写 `{ id: debian, series: "12", arch: amd64 }` 这样的版本条件。`min_version` 只在指定版本线内生效。安装和升级的单选字段可通过 `option_platforms` 限定选项适用的平台。至少保留一个通用选项，默认项不可用时自动选择首个可用项。

安装字段和可写配置项在各应用的 `data.yml` 中声明。`workbench.tuning` 关联 `apps/shared/tuning/<名称>.yml`，其中定义调优分组、翻译和推荐值。`suggest: workbench/extensions` 让安装和管理界面共用扩展目录。容器编排模板存放在 `apps/shared/compose.yml`。英文和简体中文标签是必填基线，其他有效语言可以按需补充，所有语言共用同一份编排配置。

配置字段格式支持 `directive`、`terminated`、`ini`、`section_ini` 和 `quoted`。`workbench.config_check` 选择 `test` 或 `test-reload`。面板设置 `ARMILORE_WORKBENCH=1`，调用安装时保存的应用包进行校验或校验后重载，失败时恢复原配置。提供扩展目录的应用须支持 `modules` 动作。工作台输出首行为 `extensions-v1`，其后每个已加载模块占一行，依次写入唯一标识、显示名和来源（`core`、`managed` 或 `external`），用制表符分隔。

原生 `database.sql` 应用在 `inventory.columns` 和 `inventory.account_columns` 中分别定义数据库和账号列，首列为 `database` 和 `user`。`inventory` 和 `inventory_accounts` 输出的制表符分隔字段须与列顺序一致。单库恢复使用必填的 `database` 和 `target_mode`，默认为已有空库（`existing`）。选择新建（`create`）时遇到同名库会停止，导入失败后保留新建的库。

恢复文件时，`restore.archive` 是必填文本字段。文件名 `pattern` 以 `<包名>-` 开头，单库备份以 `<包名>-db-` 开头。新 SQL 备份在扩展名前带 `-sha256` 标记，与其他可恢复的归档一样，必须保留同名的 `.sha256` 校验文件。

- 每个应用都包含 `data.yml`（Schema v1）、`run.sh`、一个图标（`logo.svg` 或 `logo.png`）、英文说明 `README.md` 和简体中文说明 `README_zh.md`。容器应用还包含 Compose 编排模板与宿主机目录映射声明。多语言字段必须提供 `en` 和 `zh-CN`，其他有效语言按维护能力选填。
- **离线校验**。本地打包和 GitHub CI 共用 Rust 工具 `catalogcheck`，检查目录结构、脚本引用、默认配置、图标、版本兼容性、依赖与冲突、Compose 服务。`package.sh` 还会在打包前检查 Shell 语法。
- **离线下载**。在 `main` 分支手动运行 [Validate Catalog](https://github.com/rowanchen-com/armilore-appstore/actions/workflows/ci.yml)，校验通过后可下载对应提交的离线包，保留 14 天。解压后执行 `sha256sum -c store.tar.gz.sha256`，再给面板安装器传入 `--appstore /路径/store.tar.gz`。该归档未签名。商店仓库不发布运行时二进制或 Release。

---

## 收录应用分类

| 分类 | 应用包 | 部署模式 | 版本与说明 |
|---|---|---|---|
| **Web 服务** | `nginx` | `standalone` | 默认本机编译，可选预编译包 |
| **运行环境** | `php` | `standalone` | `8.2.37`、`8.3.38`、`8.4.29`（默认）、`8.5.14`、`8.6.1` — 多版本独立 PHP-FPM + 官方 PIE 扩展管理器 |
| **数据库** | `mysql` | `standalone` | 默认 8.4.13，独立版可选 8.0.46 和 9.7.4 |
| **数据库** | `mariadb`、`percona` | `standalone` | 优先使用 Armilore 通用预编译包，缺包时本机编译 |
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
    ├── run.sh                      # 唯一执行入口
    ├── README.md                   # 默认英文说明
    ├── README_zh.md                # 简体中文说明
    ├── README_<locale>.md          # 可选的本地化说明，如 ja、ko、de、fr、ru、vi、zh-TW
    ├── scripts/                    # 可选，应用私有脚本（例如 install.sh、pools.sh）
    ├── defaults/                   # 可选，各版本共用的默认配置
    └── versions/                   # 每个版本一个目录
        └── <version>/
            ├── data.yml            # 版本元数据和资源文件列表
            └── <asset>             # 版本覆盖文件、sources.ini 或 docker-compose.yml
```

辅助脚本使用明确的相对路径，便于 `catalogcheck` 从 `run.sh` 追踪引用。每个应用包只声明一种部署方式。

使用 Nginx 配置的独立服务声明 `web.nginx` 或 `web.openresty`，并提供 `test` 和 `reload` 操作。在 `workbench` 中填写一个服务单元、`config_check: test-reload`、主配置和错误日志路径。安装前缀位于 `${ARMILORE_ROOT}/server/<应用 ID>/` 下，包含 `sbin/nginx`、`conf/nginx.conf`、`conf/sites-available` 和 `conf/sites-enabled`。主配置需加载已启用的站点。PHP 站点还需 `conf/fastcgi_params`。

在应用目录中调用 `install_default php.ini "$version" "$destination"` 即可初始化配置。它优先读取 `versions/<version>/php.ini`，缺省时使用 `defaults/php.ini`，并保留已存在的目标文件。仅在某一版本需要不同配置时添加同名覆盖文件，并在该版本的 `files` 列表中声明。源码校验值和 Compose 编排仍按版本独立维护。

只在 `apps/<id>/data.yml` 的 `version` 中指定推荐版本，必须与 `versions/` 下的一个目录同名。安装和选择 `default` 的构建都使用这个值。容器通过 `ARMILORE_APP_VERSION` 选择模板目录，通过 `ARG_TAG` 选择镜像标签。`detect` 只返回本机状态与版本，字段以制表符分隔。面板根据商店清单判断可升级版本。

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

Armilore 应用商店 © 2026 Rowan Chen。原创清单、配方、脚本和校验器采用 [GNU AGPL 第 3 版](LICENSE)（仅此版本）。作者署名和第三方图标授权见[许可说明](apps/shared/licenses/)。通过商店安装的软件和镜像沿用各自的许可证。
