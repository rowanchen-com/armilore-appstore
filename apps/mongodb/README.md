# MongoDB

Platform-specific upstream binaries with mongosh and authenticated local admin access.

## Standalone installation

Default version `9.0.9` · `127.0.0.1:27017` · `armilore-mongodb.service`

- Ubuntu 22.04, 24.04 and 26.04 (amd64 and arm64)
- Debian 12 and 13 (amd64 only)
- Rocky Linux and AlmaLinux 9.x starting at 9.3, and 10.x (amd64 and arm64)

AVX is required on x86_64. Includes mongosh.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/mongodb/`
