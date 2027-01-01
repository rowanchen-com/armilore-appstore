# MariaDB

Quick install uses a verified package with bundled libraries on supported systems with glibc 2.34 or later. Automatic mode builds from source if a compatible package is missing. Download and checksum failures stop the installation. A source build requires at least 2048 MiB of available RAM and 20 GiB of free space in `/var/tmp`.

## Standalone installation

Default version `11.8.10` (LTS) · `127.0.0.1:3306` · `armilore-mariadb.service`

New installations can also select the rolling release `13.1.2`.

The local administrator connects over a dedicated socket. Give each SQL server a separate port and data directory.

## Maintenance

Use full exports and individual dumps. Restore an individual dump into an empty database. Dropping a database first saves a dump. Use a logical migration for a different series.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/mariadb/`
