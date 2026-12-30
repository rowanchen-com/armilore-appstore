# PostgreSQL

Source build with SCRAM, extensions, roles and per-database restore.

## Standalone installation

Default version `18.7` · `127.0.0.1:5432` · `armilore-postgresql.service`

Select optional extensions to build, then enable them in the destination database. Upgrades rebuild the saved selection. pg_cron runs in postgres. Plan a separate migration for major versions or external tablespaces and WAL.

## Maintenance

Use full exports and individual dumps. Restore an individual dump into an empty database. Dropping a database first saves a dump. Use a logical migration for a different series.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/postgresql/`
