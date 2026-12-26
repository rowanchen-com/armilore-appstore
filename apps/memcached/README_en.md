# Memcached

Loopback-only volatile cache with UDP disabled. Local clients are unauthenticated. Restarting clears all items.

## Standalone installation

Default version `1.6.47` · `127.0.0.1:11211` · `armilore-memcached.service`

Size the cache in MiB. Store only data that can be regenerated.

## Maintenance

Uninstalling keeps data and configuration. Reinstall the retained version using the original credentials. `<root>/server/memcached/`
