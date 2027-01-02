# Armilore App Store

[Armilore](https://armilore.com) · [中文](README_zh.md) · [Panel](https://github.com/armilore/armilore) · [Container images](https://github.com/armilore/containers)

Every entry is a Docker Compose project. Each installation has its own instance name, configuration, image tag and persistent directories. The panel uses capabilities in `data.yml` to discover web engines, PHP pools and database clients.

| Role | Applications | Image source |
| --- | --- | --- |
| Web | OpenResty | `ghcr.io/armilore/openresty` |
| FastCGI | PHP 8.4, 8.5, 8.6 | `ghcr.io/armilore/php:<version>-fpm` |
| SQL | MySQL 8.4, MariaDB, PostgreSQL | `mysql`, `mariadb`, `postgres` |
| Key-value and document stores | Redis, Memcached, MongoDB | `redis`, `memcached`, `mongo` |
| Database UI | DBX | `t8y2/dbx` |

## Deployment

Install Docker Engine and the Compose plugin on Linux amd64 or arm64. Publish both [custom images](https://github.com/armilore/containers) publicly before deploying the matching catalog. Each `apps/<id>/versions/<version>/data.yml` records the exact image used by its adjacent Compose template.

The project directory is `${ARMILORE_ROOT}/docker/apps/<instance>`. Treat its `.env` and backups as secrets. OpenResty uses host networking. PHP uses a private Compose network with FastCGI on a Unix socket and a configurable TCP port (default `127.0.0.1:9000`). They mount the same website directory at the same absolute path. Assign each listening port to one instance only. Sites default to `sites/`, certificates in `panel/cert/sites/`, and shared state in `docker/sites-runtime/`. PHP listens on `docker/run/php/<instance>/php-fpm.sock`.

Before replacing an existing database, export the data with its original tools. Import into a separate supported instance and verify the data before switching clients. A catalog refresh does not convert existing services or migrate database files.

## Instance capabilities

OpenResty is the only web engine in the catalog. It reports local connection counts, protects the default HTTPS listener and reads its module list from the image. PHP offers version-aware extension presets and persists the enabled modules per instance. Review custom PIE packages before installation. They execute build steps in a derived image on the Docker host. Deploy the matching images first and use a panel that understands these capabilities.

## Catalog checks

[CI](.github/workflows/ci.yml) validates the Rust schema, checks shell syntax, renders every Compose template and exercises the lifecycle with a Docker stub. A manual run on `main` keeps `store.tar.gz` and its checksum for 14 days. Verify with `sha256sum -c store.tar.gz.sha256` and pass `--appstore /path/to/store.tar.gz` to the panel installer. The archive contains manifests and scripts. Images must be available separately.

The CI archive is unsigned. To sign a private catalog, run `bash package.sh /absolute/path/to/ed25519.pem` in a trusted build environment. Protect the key and distribute the public key independently.

© 2026 Rowan Chen. [AGPL-3.0-only](LICENSE). See [notices](apps/shared/licenses/) for third-party assets. Applications and images retain their own licenses.
