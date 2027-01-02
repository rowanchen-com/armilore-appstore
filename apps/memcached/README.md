# Memcached

Docker Compose runs `memcached:1.6.47` on `127.0.0.1:11211` by default. Only loopback TCP is published. The cache has no authentication and restarts clear all items.

The installation form and workbench set memory, maximum connections, worker threads and maximum item size in `docker/apps/<instance>/conf/memcached.conf`. Item size cannot exceed half the memory limit. The startup script validates the four options before starting Memcached. The health check requests the server version over TCP.

Restart the instance after tuning. Switching from the previous stock Compose template seeds missing configuration from the original settings. Custom templates must mount `conf` at `/etc/memcached` and use the packaged startup command to apply tuning.
