# Nginx

Choose the official stable image (default) or the mainline image. Both support static sites, HTTPS, reverse proxies and FastCGI. For Brotli or LuaJIT, choose OpenResty.

Nginx uses the host network. The initial configuration leaves TCP ports 80 and 443 free. Choose an available host port when creating a site. The container shares the panel's absolute paths for sites and PHP sockets and has read-only access to site certificates, ACME challenges and authentication files.

The first installation copies the image's `mime.types` and `fastcgi_params` into `docker/apps/<instance>/conf/`. Use the workbench to tune `nginx.conf`, check the configuration, reload Nginx and read `logs/error.log`. Connect, read and send timeouts for reverse proxies each default to 60 seconds. Put extra HTTP directives in `conf/custom.d/*.conf`. The panel manages `sites-available` and `sites-enabled` under `conf/`. Upgrades keep your configuration.

## Status and HTTPS

The workbench reads seven connection and request counters from `stub_status` through a private Unix socket inside the container. Reload an older managed instance once to add this endpoint. For a custom main configuration, include the absolute path to `conf/armilore-http.conf` inside `http` before reloading.

HTTPS protection starts disabled. Blocking unknown domains or rejecting their TLS handshakes reserves the default HTTPS listener on port 443. Remove any existing default site on that port first. Blocking alone uses a separate self-signed certificate. Handshake rejection sends no certificate. The custom port switch controls whether HTTP redirects use the site's configured HTTPS port.

The instance stores these settings in `conf/.https-guard.json` and manages the default listener in `conf/sites-enabled/00-default-https.conf`. A change must pass `nginx -t` and a graceful reload. The previous files are restored if either step fails.
