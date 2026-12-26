# Nginx

Standalone installations compile from source by default. Standard modules are also available in prebuilt packages. Extended builds add DAV, cache purge, image filter. Upgrades keep the selected profile by default.

Choose a standalone installation under `server/nginx/` or the system Nginx service. In both modes the panel renders the site configuration and the package provides configuration checks and reloads.

## Usage

Choose the running instance in Websites. Avoid overlapping listen addresses and ports. The system mode offers ModSecurity and OWASP CRS. Back up custom files before changes.

## Paths

Standalone builds use `server/` under the installation root. System packages retain their original paths. Selecting a mode does not migrate settings or replace a service.
