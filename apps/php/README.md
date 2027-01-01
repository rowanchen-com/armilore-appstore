# PHP-FPM

Choose PHP 8.4, 8.5 or 8.6. Give each installation a distinct instance name to run multiple versions together. The image includes Composer, PIE, MySQL and PostgreSQL drivers, GD, Redis and Imagick.

Select the instance in the site's PHP settings. FPM listens only on `docker/run/php/<instance>/php-fpm.sock`. The host network allows PHP to reach databases bound to the host loopback address. Site paths match the paths seen by the web server.

The workbench edits `conf/php.ini` and `conf/php-fpm.d/www.conf` under `docker/apps/<instance>/`. The image loads its extension settings before any additional `conf/conf.d/*.ini` files. Later settings can override the main file. Check the configuration before reloading and inspect `logs/php-fpm.log` for errors.

Upgrading preserves configuration. To migrate between versions, install a second instance and switch the site's runtime before removing the old instance.
