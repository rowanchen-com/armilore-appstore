# ClickHouse

Upstream LTS binary with loopback HTTP, native TCP and password authentication for default.

## Standalone installation

Default version `26.8.77.10` · `127.0.0.1:8123` · `armilore-clickhouse.service`

The native TCP port defaults to 9000. Choose a different port for HTTP, which defaults to 8123.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/clickhouse/`
