# MySQL

Docker Compose runs `mysql:8.4.13` (8.4 LTS) on `127.0.0.1:3306` by default. Choose a free host port for each instance.

The image creates the optional database and sets the `root` password only when `docker/apps/<instance>/data/` is empty. Restart after editing `conf/my.cnf`.
