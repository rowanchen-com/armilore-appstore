# PHP-FPM

Choose PHP 8.4, 8.5 or 8.6. Give each installation a distinct instance name to run multiple versions together. The image includes Composer and PIE.

Select the instance in the site's PHP settings. FPM listens only on `docker/run/php/<instance>/php-fpm.sock`. The host network allows PHP to reach databases bound to the host loopback address. Site paths match the paths seen by the web server.

## Choosing extensions

The image keeps OPcache, PDO MySQL, MySQLi, PDO PostgreSQL, mbstring, GD, zip, intl, bcmath and exif enabled. The Default preset adds sockets, SOAP, XSL, calendar, gettext, Redis and Imagick. You can also start from WordPress, Laravel, Flarum or Development, then adjust the selection. Clearing all optional choices leaves only the required modules and PHP built-ins. Availability depends on the PHP version.

The workbench lists the modules loaded by PHP and the extensions available in the image. Enabling a prebuilt module writes `conf/extensions-enabled/10-<name>.ini` under `docker/apps/<instance>/`. Disabling it removes that file. The panel checks PHP-FPM configuration and loaded modules before a graceful reload. The settings survive container recreation. Keep your own INI files in `conf/conf.d/`, which PHP scans last. Avoid enabling the same module there.

## Custom PIE packages

Enter a trusted `vendor/package` name. A package already supplied by the image uses the prebuilt switch when available. Other packages require network access, Docker BuildKit and a compatible build environment. Each package must provide one distinct loadable PHP module. A build runs third-party code and can take several minutes.

The instance records package names in `.env` and the build recipe in `.armilore-pie/Dockerfile`. Docker receives only the recipe as build context. Compose switches to `armilore-php-<instance>:<version>-fpm` through its generated override. Changing packages recreates the container and can briefly interrupt requests. Removing the last package switches back to the base image. Failed validation restores the previous configuration and image. Keep the local image for offline recovery.

## Configuration and upgrades

The workbench edits `conf/php.ini` and `conf/php-fpm.d/www.conf`. Inspect `logs/php-fpm.log` for errors. When upgrading an instance that predates the extension catalog, refresh its Compose template to add the extension mount. Upgrades keep your configuration and rebuild custom packages for the target image. Check compatibility before switching versions. For migration, install a second instance and switch the site's runtime before removing the old instance.
