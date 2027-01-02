# Redis

Docker Compose 使用 `redis:8.12.2` 或 `redis:8.10.5`，默认监听 `127.0.0.1:6379`，必须设置密码。

默认每秒同步 AOF，并在 `docker/apps/<instance>/data/` 保存 RDB 快照，也可选择仅使用 RDB。修改 `conf/redis.conf` 后请重启实例。密码由实例设置单独管理。

安装和调优均可设置 `maxclients`、`hz`、`slowlog-log-slower-than` 和 `slowlog-max-len`。慢日志阈值使用微秒，`-1` 关闭记录，`0` 记录所有命令。健康检查通过 `redis-cli` 认证后确认收到 `PONG`。
