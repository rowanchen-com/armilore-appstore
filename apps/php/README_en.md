# PHP

PHP compiles from source by default. You can add support for AVIF images, LiteSpeed and systemd. Quick install uses a prebuilt package without these extra features.

Standalone PHP supports co-installed FPM versions and PIE extensions.

Standalone installations seed `etc/conf.d/99-armilore.ini` from `defaults/php.ini` or a release-specific override. Reinstalls and upgrades preserve an existing file.

## Usage

Choose a PHP version during installation. Check the socket when binding a website. Migrate dependent sites and back up configuration and custom extensions before removal.

## Paths

Files are installed under `<root>/server/php/`.
