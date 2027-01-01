# MongoDB

按系统与架构匹配官方包，包含 mongosh，启用本机 admin 认证。

## 独立安装

默认版本 `9.0.9` · `127.0.0.1:27017` · `armilore-mongodb.service`

- Ubuntu 22.04、24.04 和 26.04（amd64、arm64）
- Debian 12 和 13（仅 amd64）
- Rocky Linux 和 AlmaLinux 的 9.x（从 9.3 起）及 10.x 系列（amd64、arm64）

x86_64 需要 AVX。软件包自带 mongosh。

## 维护

停机备份包含数据、配置和凭据。请保护备份目录。恢复时填写任务输出的同版本归档文件名，保留旁边的 .sha256 校验文件。

卸载保留数据和配置。保留数据后应重装原版本并沿用原凭据。 `<root>/server/mongodb/`
