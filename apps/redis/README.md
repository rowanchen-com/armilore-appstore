# Redis

Docker Compose runs `redis:8.12.2` or `redis:8.10.5` on `127.0.0.1:6379` by default. A password is required.

The default mode combines AOF writes every second with RDB snapshots in `docker/apps/<instance>/data/`. You can also select RDB only. Restart after editing `conf/redis.conf`. Keep the password in the instance settings.

Installation and tuning share `maxclients`, `hz`, `slowlog-log-slower-than` and `slowlog-max-len`. The slow log threshold is in microseconds. Use `-1` to disable logging or `0` to log every command. The health check authenticates with `redis-cli` and expects `PONG`.
