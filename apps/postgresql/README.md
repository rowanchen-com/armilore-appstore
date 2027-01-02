# PostgreSQL

Docker Compose runs `postgres:18.7` or `postgres:19.0` on `127.0.0.1:5432` by default. The image sets the `postgres` password on first initialization.

Each instance mounts `docker/apps/<instance>/data/` at `/var/lib/postgresql`. Restart after editing `conf/postgresql.conf`. Migrate between major versions using a logical backup and a fresh instance.

The installation form and workbench share the connection limit and `shared_buffers` in `conf/postgresql.conf`. While the instance is running, the workbench validates the file using `postgres -C port` with the active version’s data directory. `pg_isready` checks for TCP connections to the `postgres` database.
