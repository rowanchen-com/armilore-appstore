# PostgreSQL

Manage local databases, roles, connect privileges and logical backups through the postgres system account.

## Usage

Restore individual dumps into empty databases. Deletion requires a successful dump. Restore full SQL exports manually. For a major migration, provision a newer local cluster, required roles and extensions first. Use the preflight action with a new database name and the destination port. The default source and the destination must both accept local socket access by the postgres OS user.

Pause application writes before copying a trusted database. The task retains a dump and digest, creates a new database, restores in a transaction and compares table counts. It never drops the original or redirects clients. Failure can leave an empty destination. Verify application data and access before cutover.

## Platforms

Uses APT on Debian or Ubuntu. Available versions depend on the configured repositories.
