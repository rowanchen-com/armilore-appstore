# OpenResty

Run the Armilore OpenResty image with LuaJIT, Brotli compression and GeoIP2 support. GeoIP2 lookups require a compatible database that you supply.

Choose this instance when creating a site. It uses the host network, so each listener must have a free host port. No default site binds port 80. The server sees the same absolute paths as the panel for document roots, certificates, ACME challenges, authentication files, caches and PHP sockets.

The initial installation copies `mime.types` and `fastcgi_params` from the image. Keep site files under panel control and place additional HTTP directives in `docker/apps/<instance>/conf/custom.d/*.conf`. The workbench edits `conf/nginx.conf` and reads `logs/error.log` under the same instance directory. Check the configuration before reloading. Upgrades keep your configuration.
