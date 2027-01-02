# PostgreSQL

Docker Compose 使用 `postgres:18.7` 或 `postgres:19.0`，默认监听 `127.0.0.1:5432`。首次初始化时设置 `postgres` 密码。

每个实例将 `docker/apps/<instance>/data/` 挂载到 `/var/lib/postgresql`。修改 `conf/postgresql.conf` 后请重启实例。跨大版本迁移请将逻辑备份恢复到新实例。

安装表单和工作台共用 `conf/postgresql.conf` 中的连接上限和 `shared_buffers`。实例运行时，工作台使用当前版本的数据目录执行 `postgres -C port` 检查配置。健康检查使用 `pg_isready` 确认 `postgres` 数据库可通过 TCP 连接。
