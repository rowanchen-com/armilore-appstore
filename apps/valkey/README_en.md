# Valkey

Source build with AOF and RDB. Select a separate port when running alongside Redis.

## Standalone installation

Default version `9.2.2` · `127.0.0.1:6379` · `armilore-valkey.service`

Defaults to AOF with a one-second sync interval and RDB snapshots. Data is separate from Redis.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/valkey/`
