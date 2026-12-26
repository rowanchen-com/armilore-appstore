# MariaDB

Automatic mode prefers an Armilore build on Ubuntu 24.04. A missing release (HTTP 404) or another distribution selects a source build. Allow at least 20 GiB of temporary space and 2800 MiB of available RAM.

## Standalone installation

Default version `11.8.10` · `127.0.0.1:3306` · `armilore-mariadb.service`

The local administrator connects over a dedicated socket. Give each SQL server a separate port and data directory.

## Maintenance

Use full exports and individual dumps. Restore an individual dump into an empty database. Dropping a database first saves a dump. Use a logical migration for a different series.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/mariadb/`
