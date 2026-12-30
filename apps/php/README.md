# PHP

Choose an unused PHP version to install alongside existing FPM instances. Source builds allow individual selection of AVIF, LiteSpeed and FPM systemd support. Quick install uses the standard build.

Both methods support extension selection and versioned PIE packages. PIE builds extensions locally, so choose packages compatible with the target PHP version. Rebuilding a version retains its build options and compatible shared extensions.

Standalone installations seed `etc/conf.d/99-armilore.ini` from `defaults/php.ini` or a release-specific override. Reinstalls and upgrades preserve an existing file.

## Usage

Tuning follows the load order. When `conf.d/99-armilore.ini` or `php-fpm.d/zz-armilore.conf` overrides a setting, the panel shows its source and writes the change to that file. It checks the configuration and reloads FPM only if running. For existing instances, sync the store and update the management script.

Sites bind to a specific PHP installation. Armilore checks that FPM accepts connections on `run/php-fpm.sock` under the version directory. Rebuilding keeps the binding. Move linked sites before uninstalling. If you reinstall the same version, select the new target before retrying a migration.

In **Extensions**, filter by status and select multiple modules to install or remove in one task. Reuse templates across versions. Applying a template selects missing extensions for review. Built-in and externally managed modules are read-only.

Open **Manage versions** on the installed PHP instance and choose a target. New versions have separate configurations. Compare extensions and select up to 100 sites per batch. Review sites with custom Nginx configuration individually. Both versions remain installed so you can switch back.

For PHP 8.6, review Swoole compatibility manually. It is left unchecked during version changes. If the target is installed, select missing extensions in **Manage versions** and install them separately. Review the results before switching sites. If new extensions are missing, the batch stops before changing any site.

A rebuild checks previously loaded extensions and preserves the service state. If an extension change prevents other modules from loading or fails validation or reload, the script attempts to restore the module files and PIE configuration. Back up custom configuration and migrate dependent sites before removal.

## Paths

Files are installed under `<root>/server/php/<version>/`.
