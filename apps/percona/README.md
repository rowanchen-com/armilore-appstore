# Percona Server

Quick install is available on Ubuntu 24.04. With automatic fallback enabled, other systems and versions without a package compile from source. Allow at least 20 GiB of temporary space and 2800 MiB of available RAM for compilation.

## Standalone installation

Default version `8.4.13` · `127.0.0.1:3306` · `armilore-percona.service`

The local administrator connects over a dedicated socket. Give each SQL server a separate port and data directory.

## Maintenance

Use full exports and individual dumps. Restore an individual dump into an empty database. Dropping a database first saves a dump. Use a logical migration for a different series.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/percona/`
