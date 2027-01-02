# OpenResty

The Armilore OpenResty image includes LuaJIT and five prebuilt dynamic modules. Brotli and GeoIP2 are selected by default. You can also enable RTMP, WebDAV extensions and HTTP response substitutions. GeoIP2 lookups require a compatible database that you supply.

Choose this instance when creating a site. It uses the host network. HTTP and HTTPS listen on all interfaces on ports 80 and 443 by default. Choose distinct ports and a specific address when needed. The website directory defaults to `sites/` under the installation root. Choose an absolute path without symlinks at installation time. The server sees the same absolute paths as the panel for document roots, certificates, ACME challenges, authentication files, caches and PHP sockets.

The first installation copies `mime.types` and `fastcgi_params` from the image. Place extra HTTP directives in `docker/apps/<instance>/conf/custom.d/*.conf`. Use the workbench to edit `conf/nginx.conf` and read `logs/error.log` under the same instance directory. Connect, read and send timeouts for reverse proxies each default to 60 seconds.

## Modules and status

Select modules during installation or in the workbench. The instance reads the image's `manifest.json` and saves the selection in `conf/modules-enabled/armilore.conf` across rebuilds. Disabling Brotli suspends its managed HTTP settings and enabling it restores them. Remove references to disabled modules from your own site files and includes first.

Upgrade older images to a build with the module manifest before changing modules. Reload an older managed configuration once to enable the seven `stub_status` counters on a private Unix socket inside the container. For a custom main configuration, include the absolute path to `conf/modules-enabled/*.conf` at the top and `conf/armilore-http.conf` inside `http`.

## HTTPS protection

Protection starts disabled. Blocking unknown domains or rejecting their TLS handshakes reserves the default HTTPS listener on the configured HTTPS port. Clear any existing default site setting on that port first. Blocking alone uses a separate self-signed certificate. Handshake rejection sends no certificate. The custom port switch controls whether HTTP redirects use the site's configured HTTPS port.

The instance stores these settings in `conf/.https-guard.json` and manages the default listener in `conf/sites-enabled/00-default-https.conf`. Module and HTTPS changes must pass `nginx -t` and a graceful reload. The previous files are restored if either step fails.
