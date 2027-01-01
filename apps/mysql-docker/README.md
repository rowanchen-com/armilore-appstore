# MySQL

Docker Compose deploys `mysql:8.4.13` (8.4 LTS). Each instance stores its data and configuration under `docker/apps/<instance>/`. The suggested instance name is `mysql`, then `mysql-2`, `mysql-3` and so on if the name is taken.

## Coexistence

- If native MySQL/MariaDB already binds port `3306`, assign `3307` or `3308` during installation to run both engines simultaneously without conflict.
- The default listener is `127.0.0.1`. Choose a different free host port for each instance.

The initial database and root password apply only when initializing an empty data directory. Port changes and rebuilds preserve these settings. Manage existing databases and passwords in MySQL.
