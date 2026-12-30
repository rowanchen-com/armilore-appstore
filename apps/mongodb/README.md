# MongoDB

Platform-specific upstream binaries with mongosh and authenticated local admin access.

## Standalone installation

Default version `9.0.9` · `127.0.0.1:27017` · `armilore-mongodb.service`

Available for Ubuntu 22.04 and 24.04, Rocky Linux and AlmaLinux 9.x starting at 9.3, and Debian 12 (amd64 only). AVX is required on x86_64. Includes mongosh.

## Maintenance

The offline archive includes data, configuration and credentials. Keep it private. Restore using the matching version and the filename from the backup log. Keep the adjacent .sha256 file.

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/mongodb/`
