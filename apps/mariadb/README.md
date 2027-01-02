# MariaDB

Docker Compose defaults to `mariadb:11.8.10` on `127.0.0.1:3306`. Versions `12.3.4` and `13.1.2` are also available. Choose a free port if another server uses 3306.

An empty `docker/apps/<instance>/data/` triggers initial database and `root` password setup. Restart after editing `conf/my.cnf`. Use a logical backup to migrate between series.

Installation sets the InnoDB buffer pool, maximum connections and packet limit in `conf/my.cnf`. The workbench edits the same file and checks it with `mariadbd --verbose --help` while the instance is running. The image health check verifies connectivity and InnoDB initialization.
