# Memcached

Docker Compose runs `memcached:1.6.47` on `127.0.0.1:11211` by default. Only loopback TCP is published. The cache has no authentication and restarts clear all items.

Set memory, worker threads and the connection limit in the instance settings. Compose files live in `docker/apps/<instance>/`.
