# ClickHouse

官方 LTS 包，支持本机 HTTP 和原生 TCP，启用 default 账号密码。

## 独立安装

默认版本 `26.8.77.10` · `127.0.0.1:8123` · `armilore-clickhouse.service`

原生 TCP 默认使用 9000，HTTP 默认使用 8123，两个端口必须不同。

## 维护

停机备份包含数据、配置和凭据。请保护备份目录。恢复时填写任务输出的同版本归档文件名，保留旁边的 .sha256 校验文件。

卸载保留数据和配置。保留数据后应重装原版本并沿用原凭据。 `<root>/server/clickhouse/`
