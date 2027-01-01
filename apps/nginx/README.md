# Nginx

Choose the official stable image (default) or the mainline image. Both support static sites, HTTPS, reverse proxies and FastCGI. For Brotli or LuaJIT, choose OpenResty.

Nginx uses the host network. Assign each listener an available host port when creating the site. The initial configuration has no default listener. The container shares the panel's absolute paths for sites and PHP sockets and has read-only access to site certificates, ACME challenges and authentication files.

The first installation copies the image's `mime.types` and `fastcgi_params` into `docker/apps/<instance>/conf/`. Use the workbench to tune `nginx.conf`, check the configuration, reload Nginx and read `logs/error.log`. Put your extra HTTP directives in `conf/custom.d/*.conf`. The panel manages `sites-available` and `sites-enabled` under `conf/`. Upgrades keep your configuration.
