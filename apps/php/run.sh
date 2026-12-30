#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/deploy.sh
source ../shared/scripts/build.sh

PHP_BASE="${ARMILORE_SERVER_DIR}/php"
ver="${ARMILORE_APP_VERSION:?Missing PHP version}"
[[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -f versions/$ver/data.yml ]] || { echo "Unknown PHP version: $ver" >&2; exit 2; }

php_dir()  { printf '%s/%s\n' "$PHP_BASE" "$1"; }
php_unit() { printf 'armilore-php%s-fpm.service\n' "$1"; }

php_fpm_cmd() {
    local ver="$1" dir
    shift
    dir="$(php_dir "$ver")"
    PHP_INI_SCAN_DIR="${dir}/etc/conf.d" "${dir}/sbin/php-fpm" -y "${dir}/etc/php-fpm.conf" -c "${dir}/etc/php.ini" "$@"
}

php_cli_cmd() {
    local ver="$1" dir
    shift
    dir="$(php_dir "$ver")"
    PHP_INI_SCAN_DIR="${dir}/etc/conf.d" "${dir}/bin/php" -c "${dir}/etc/php.ini" "$@"
}

source ./scripts/extensions.sh

source ./scripts/install.sh
source ./scripts/pools.sh

link_default_cli() {
    local ver="$1" dir
    dir="$(php_dir "$ver")"
    test -x "${dir}/bin/php" || { echo "PHP ${ver} CLI not found at ${dir}/bin/php" >&2; exit 1; }
    armilore_symlink "${dir}/bin/php" "/usr/local/bin/php"
}

case "$1" in
    detect)
        dir="$(php_dir "$ver")"
        if [[ ! -x $dir/sbin/php-fpm ]]; then
            echo absent
            exit 0
        fi
        reported="$("$dir/sbin/php-fpm" -n -v)"
        [[ $reported == "PHP $ver "* ]] || { echo "Unexpected PHP-FPM version for $ver" >&2; exit 1; }
        status=stopped
        if [[ -S "$dir/run/php-fpm.sock" ]] && systemctl is-active --quiet "$(php_unit "$ver")"; then
            status=running
        fi
        printf '%s\t%s\n' "$status" "$ver"
        ;;

    install)
        install_or_upgrade_php install "$ver" ;;

    upgrade)
        install_or_upgrade_php upgrade "$ver" ;;

    uninstall)
        dir="$(php_dir "$ver")"
        unit="$(php_unit "$ver")"
        deployment_remove_unit "$unit"
        [[ -L /usr/local/bin/php && $(readlink -f /usr/local/bin/php 2>/dev/null || true) == "${dir}/bin/php" ]] && rm -f /usr/local/bin/php
        rm -rf "$dir"
        echo "Removed standalone PHP ${ver} completely from ${dir}." ;;

    start|stop|restart|reload)
        systemctl "$1" "$(php_unit "$ver")" ;;

    set-default)
        link_default_cli "$ver"
        /usr/local/bin/php -v ;;

    modules)
        if [[ ${ARMILORE_WORKBENCH:-} == 1 ]]; then
            module_report "$ver"
        else
            php_cli_cmd "$ver" -m
        fi ;;

    test)
        php_fpm_cmd "$ver" -t ;;

    tuning)
        php_fpm_cmd "$ver" -tt 2>&1 | grep -E 'pm\.max_children|pm\.max_requests|php_admin_value\[(memory_limit|upload_max_filesize|post_max_size|max_execution_time)\]' ;;
    tune)
        dir="$(php_dir "$ver")"
        unit="$(php_unit "$ver")"
        file="$dir/etc/php-fpm.d/zz-armilore.conf"
        [[ -f "$dir/etc/php-fpm.d/www.conf" && ! -L "$file" ]] || exit 2
        for value in "$ARG_WORKERS" "$ARG_REQUESTS" "$ARG_MEMORY" "$ARG_UPLOAD" "$ARG_SECONDS"; do
            [[ $value =~ ^[1-9][0-9]{0,5}$ ]] || exit 2
        done
        (( ARG_WORKERS >= 8 && ARG_WORKERS <= 2048 && ARG_MEMORY >= 16 && ARG_MEMORY <= 16384 && ARG_UPLOAD <= 4096 && ARG_SECONDS <= 86400 )) || exit 2
        active=0
        if systemctl is-active --quiet "$unit"; then active=1; fi
        stage="$(mktemp -d "$dir/etc/.tune-XXXXXXXX")"
        changed=0
        rollback_tuning() {
            if (( changed )); then
                if [[ -f "$stage/old" ]]; then
                    mv -f -- "$stage/old" "$file" || return 1
                else
                    rm -f -- "$file" || return 1
                fi
                if (( active )); then systemctl reload "$unit" || echo "FPM reload failed after rollback" >&2; fi
            fi
            rm -f -- "$stage/old" "$stage/new"
            rmdir "$stage"
        }
        trap rollback_tuning EXIT
        if [[ -e "$file" ]]; then
            [[ -f "$file" ]] || exit 2
            cp -p -- "$file" "$stage/old"
        fi
        cat > "$stage/new" <<EOF
[www]
pm.max_children = $ARG_WORKERS
pm.max_requests = $ARG_REQUESTS
php_admin_value[memory_limit] = ${ARG_MEMORY}M
php_admin_value[upload_max_filesize] = ${ARG_UPLOAD}M
php_admin_value[post_max_size] = $((ARG_UPLOAD + 8))M
php_admin_value[max_execution_time] = $ARG_SECONDS
EOF
        chmod 0644 "$stage/new"
        changed=1
        mv -f -- "$stage/new" "$file"
        php_fpm_cmd "$ver" -t
        if (( active )); then systemctl reload "$unit"; fi
        changed=0
        cat "$file" ;;
    info)
        dir="$(php_dir "$ver")"
        php_cli_cmd "$ver" -v
        php_cli_cmd "$ver" --ini
        echo "FPM Socket: ${dir}/run/php-fpm.sock"
        if [[ -x "${ARMILORE_TOOLS_DIR}/pie" ]]; then
            echo "PIE Binary: ${ARMILORE_TOOLS_DIR}/pie"
            php_cli_cmd "$ver" "${ARMILORE_TOOLS_DIR}/pie" --version 2>/dev/null || true
        fi ;;

    pool-list)
        dir="$(php_dir "$ver")"
        shopt -s nullglob
        for file in "$dir"/etc/php-fpm.d/armilore-*.conf; do
            [[ -f "$file" && ! -L "$file" ]] || continue
            pool="$(basename "$file" .conf)"
            pool="${pool#armilore-}"
            valid_pool_name "$pool" || continue
            socket="$(pool_socket "$ver" "$pool")"
            printf '%s\t%s\t%s\n' "$pool" "$socket" "$(grep -E '^user[[:space:]]*=' "$file" | head -n1 | sed 's/^[^=]*=[[:space:]]*//')"
        done
        exit 0 ;;

    pool-create)
        pool_create "$ver" "${ARG_POOL:?}" "${ARG_USER:?}" "${ARG_WORKERS:-4}" ;;

    pool-update)
        pool_update "$ver" "${ARG_POOL:?}" "${ARG_USER:?}" "${ARG_WORKERS:-4}" ;;

    pool-remove)
        pool_remove "$ver" "${ARG_POOL:?}" ;;

    add|remove)
        pie_change "$1" "$ver" "${ARG_EXTENSIONS:?}" ;;

    *)
        exit 2 ;;
esac
