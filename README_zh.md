# Armilore 应用商店

[官网](https://armilore.com) · [English](README.md) · [面板](https://github.com/armilore/armilore) · [定制镜像](https://github.com/armilore/containers)

每个应用实例使用独立的 Docker Compose 项目，分别管理名称、配置、镜像标签和持久化目录。面板根据 `data.yml` 中声明的能力识别 Web 引擎、PHP 运行时和数据库客户端。

| 类型 | 应用 | 镜像来源 |
| --- | --- | --- |
| Web | OpenResty | `ghcr.io/armilore/openresty` |
| FastCGI | PHP 8.4、8.5、8.6 | `ghcr.io/armilore/php:<version>-fpm` |
| SQL | MySQL 8.4、MariaDB、PostgreSQL | `mysql`、`mariadb`、`postgres` |
| 缓存与文档数据库 | Redis、Memcached、MongoDB | `redis`、`memcached`、`mongo` |
| 数据库管理工具 | DBX | `t8y2/dbx` |

## 部署

在 Linux amd64 或 arm64 主机上安装 Docker Engine 和 Compose 插件。先公开发布两类[定制镜像](https://github.com/armilore/containers)，再部署相应商店。每个 `apps/<id>/versions/<version>/data.yml` 记录同目录 Compose 模板的精确镜像版本。

项目位于 `${ARMILORE_ROOT}/docker/apps/<instance>`。请保护包含凭据的 `.env` 和备份。OpenResty 使用主机网络，PHP 使用独立的 Compose 网络，并通过 Unix 套接字和可配置的 TCP 端口（默认 `127.0.0.1:9000`）提供 FastCGI 服务。两者以相同的绝对路径挂载网站目录。每个监听端口只分配给一个实例。网站默认位于 `sites/`，证书位于 `panel/cert/sites/`，共享运行数据位于 `docker/sites-runtime/`。PHP 监听 `docker/run/php/<instance>/php-fpm.sock`。

更换已有数据库前，请用原服务的工具导出数据，导入到单独的新实例并验证后再切换客户端。刷新商店不会自动转换已有服务或迁移数据库文件。

## 实例能力

商店统一由 OpenResty 提供 Web 引擎，支持查看本地连接指标、配置默认 HTTPS 防护，并从镜像读取动态模块清单。PHP 按版本提供扩展预设，启用状态随实例持久化。自定义 PIE 包会在 Docker 主机上执行派生镜像的构建步骤，请先核对包来源。部署前先发布匹配的镜像，并使用已支持这些能力的面板。

## 校验与打包

[CI](.github/workflows/ci.yml) 使用 Rust 校验器检查清单，检查脚本语法，逐版本渲染 Compose 模板，并用模拟的 Docker 命令验证生命周期。在 `main` 手动运行成功后，`store.tar.gz` 与校验文件保留 14 天。用 `sha256sum -c store.tar.gz.sha256` 核对文件，安装面板时传入 `--appstore /路径/store.tar.gz`。离线包只含清单和脚本，镜像需单独准备。

CI 归档未签名。如需签名，在可信构建环境执行 `bash package.sh /绝对路径/ed25519.pem`，妥善保管私钥并通过独立渠道分发公钥。

© 2026 Rowan Chen。采用 [AGPL-3.0-only](LICENSE)，第三方资源见[许可说明](apps/shared/licenses/)。应用和镜像遵循各自的许可证。
