# Nginx

Use a standalone installation under `server/nginx/` or the system Nginx on Debian or Ubuntu. Both use `templates/site.conf.tmpl`.

## Usage

Choose the running instance in Websites. Avoid overlapping listen addresses and ports. The system mode offers ModSecurity and OWASP CRS. Back up custom files before changes.

## Paths

Standalone builds use `server/` under the installation root. System packages retain their original paths. Selecting a mode does not migrate settings or replace a service.
