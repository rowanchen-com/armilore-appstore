# Nginx

Source builds let you select WebDAV extensions, cache purging and image filtering independently. Rebuilds reuse the previous selection and leave stopped services stopped. Before switching to the standard prebuilt package, check whether any sites depend on optional modules.

Nginx installs under `server/nginx/`. The panel renders the site configuration and the package provides configuration checks and reloads.

## Usage

Start Nginx from the app store before creating a website. You can validate and save a configuration while the service is stopped. Changes take effect on the next start.

New configurations include `conf/custom.d/*.conf` inside the `http` block. Upgrades preserve the existing `nginx.conf`. The package validates this include before reload.

## Paths

Files are installed under `<root>/server/nginx/`.
