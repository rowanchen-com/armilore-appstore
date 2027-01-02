# PHP-FPM

Choose PHP 8.4, 8.5 or 8.6. Give each installation a distinct instance name to run multiple versions together. The image includes Composer and PIE.

Select the instance in the site's PHP settings. The primary FPM pool listens on `docker/run/php/<instance>/php-fpm.sock`. A separate on-demand pool is published on `127.0.0.1:9000` by default. Use a distinct host port for each instance and keep access restricted to trusted clients. Both pools share the web server’s site paths.

The FPM tuning form manages the two pools separately. The TCP pool in `conf/php-fpm.d/tcp.conf` starts workers on demand, with up to 8 workers, a 30-second idle timeout and 1,000 requests per worker by default. Keep the port and address in a custom Compose template consistent with these instance settings. Deployment checks the published binding.

When migrating from host networking, update any database connections that point to `127.0.0.1`. On the Compose network that address belongs to the PHP container. Rolling back to a host-network release disables the TCP pool and preserves its settings in `tcp.conf.disabled`. Switching back to a bridge network restores them.

## Choosing extensions

The image keeps OPcache, PDO MySQL, MySQLi, PDO PostgreSQL, mbstring, GD, zip, intl, bcmath and exif enabled. The Default preset adds sockets, SOAP, XSL, calendar, gettext, pcntl, shmop, sysvsem, Redis and Imagick on all three PHP versions. You can also start from WordPress, Laravel, Flarum, PbootCMS, SeaCMS, Typecho or Development, then adjust the selection. When you select PHP 8.6, the panel skips unsupported extensions in these presets. Clearing all optional choices leaves only the required modules and PHP built-ins.

The workbench lists the modules loaded by PHP. It distinguishes built-ins, required core extensions, official and third-party prebuilt modules, and custom PIE packages. Enabling a prebuilt module writes `conf/extensions-enabled/10-<name>.ini` under `docker/apps/<instance>/`. Disabling it removes that file. The panel checks PHP-FPM configuration and loaded modules before a graceful reload. The settings survive container recreation. Keep your own INI files in `conf/conf.d/`, which PHP scans last. Avoid enabling the same module there.

Applying a built-in preset adds missing, compatible prebuilt modules together and leaves other modules enabled. The workbench restores the previous INI files if validation or reload fails. Review the manual selection before removing modules.

## Custom PIE packages

The selected mirror applies to Debian packages and Composer when building custom extensions. If the mirror lacks a Composer index, the build uses Packagist. Prebuilt module switches require no downloads.

Enter a trusted `vendor/package` name. A package already supplied by the image uses the prebuilt switch when available. Other packages require network access, Docker BuildKit and a compatible build environment. Each package must provide one distinct loadable PHP module. A build runs third-party code and can take several minutes.

The instance records package names in `.env` and the build recipe in `.armilore-pie/Dockerfile`. Docker receives only the recipe as build context. Compose switches to `armilore-php-<instance>:<version>-fpm` through its generated override. Changing packages recreates the container and can briefly interrupt requests. Removing the last package switches back to the base image. Failed validation restores the previous configuration and image. Keep the local image for offline recovery.

## Configuration and rebuilds

The source editor manages `conf/php.ini`, `conf/php-fpm.conf` and `conf/php-fpm.d/www.conf`. Keep the instance paths for pool includes, sockets and logs. Start the runtime before saving or restoring. The panel snapshots the current files, checks the candidate with `php-fpm -t` and verifies that the new workers respond. Use the history view to compare and restore saved configurations.

The status view reads aggregate counters from the primary pool through a private socket inside the container. Keep `/status` private in custom web server rules, including when it appears as FastCGI path information. The published TCP pool has no status handler. Set the slow request threshold to a duration such as `5s`, or to `0` to stop recording. Clearing `logs/slow.log` leaves `logs/php-fpm.log` and the container log intact.

Every update requires a reviewed container rebuild, including patch releases. Rebuilding keeps your configuration and rebuilds custom packages for the target image. For a different major or minor version, install a parallel runtime, check extension compatibility and switch the site before removing the old instance.
