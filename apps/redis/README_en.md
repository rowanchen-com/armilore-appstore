# Redis

Source build with authentication, a memory limit and AOF or RDB persistence.

## Standalone installation

Default version `8.12.2` · `127.0.0.1:6379` · `armilore-redis.service`

By default AOF syncs once per second alongside RDB snapshots. RDB-only mode is optional. The default policy rejects writes when out of memory.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/redis/`
