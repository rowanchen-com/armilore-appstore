# PHP

Standalone installations compile from source by default. Standard modules are also available in prebuilt packages. Extended builds add AVIF, LiteSpeed, systemd. Upgrades keep the selected profile by default.

Standalone PHP supports co-installed FPM versions and PIE extensions. System mode discovers distribution FPM services and sockets.

## Usage

Select the deployment and version in Runtimes. Check the socket when binding a website. Migrate dependent sites and back up configuration and custom extensions before removal.

## Paths

Standalone builds use `server/` under the installation root. System packages retain their original paths. Selecting a mode does not migrate settings or replace a service.
