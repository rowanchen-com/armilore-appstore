# MySQL (Docker)

Containerized multi-instance MySQL supporting 8.4 LTS and 8.0 side-by-side. Fully isolated from host native MariaDB or MySQL installations.

## Coexistence

- If native MySQL/MariaDB already binds port `3306`, assign `3307` or `3308` during installation to run both engines simultaneously without conflict.

The initial database and root password apply only when initializing an empty data directory. Port changes and rebuilds preserve these settings. Manage existing databases and passwords in MySQL.
