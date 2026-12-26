# PHP

Standalone installations compile from source by default. Standard modules are also available in prebuilt packages. Extended builds add AVIF, LiteSpeed, systemd. Upgrades keep the selected profile by default.

Standalone PHP supports co-installed FPM versions and PIE extensions.

Standalone installations seed `etc/conf.d/99-armilore.ini` from `defaults/php.ini` or a release-specific override. Reinstalls and upgrades preserve an existing file.

## Usage

Choose a PHP version during installation. Check the socket when binding a website. Migrate dependent sites and back up configuration and custom extensions before removal.

## Paths

Files are installed under `<root>/server/php/`.
