# Redis

Docker Compose 使用 `redis:8.12.2` 或 `redis:8.10.5`，默认监听 `127.0.0.1:6379`，必须设置密码。

默认每秒同步 AOF，并在 `docker/apps/<instance>/data/` 保存 RDB 快照，也可选择仅使用 RDB。修改 `conf/redis.conf` 后请重启实例。密码由实例设置单独管理。
