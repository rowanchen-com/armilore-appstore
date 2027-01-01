# DBX

Docker Compose deploys the database client from `t8y2/dbx:0.6.86`. The default listener is `127.0.0.1:4224` and persistent data lives in `docker/apps/dbx/`.

## Usage

Requires Docker and the Compose plugin. Set a password before exposing the service. Back up `data/` and `backups/` before upgrading. An image rollback does not restore database contents.

## Paths

`data/` stores application state, `backups/` stores exports and `logs/` stores logs. Uninstall preserves these directories.
