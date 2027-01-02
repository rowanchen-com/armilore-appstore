#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh
source ./scripts/extensions.sh
source ./scripts/pie.sh

ARMILORE_TAG_SUFFIX=-fpm

write_env() {
    local tag="${ARG_TAG:?Missing image version}"
    [[ $tag =~ ^[0-9]+(\.[0-9]+){2,3}$ && -f versions/$tag/data.yml ]] || return 2
    printf 'APP_IMAGE_TAG=%s\n' "$tag" > "$1"
}

prepare_install() {
    local conf="$dir/conf" run="$ARMILORE_DOCKER_DIR/run" path
    local socket="$run/php/$inst/php-fpm.sock"
    # Linux sockaddr_un reserves one byte for the terminating NUL.
    (( ${#socket} < 108 )) || { echo 'FastCGI socket path too long' >&2; return 2; }
    for path in "$conf"/{conf.d,php-fpm.d} "$ARMILORE_SITES_DIR" "$run" "$run/php" "$run/php/$inst"; do
        [[ ! -L $path ]] || return 1
        mkdir -p -- "$path"
    done
    [[ ! -L $socket && ( ! -e $socket || -S $socket ) ]] || return 1
    # The host-only parent blocks local users. Web workers traverse its bind-mounted child.
    chmod 0700 "$run"
    chmod 0711 "$run/php" "$run/php/$inst"
    chmod go+x "$ARMILORE_SITES_DIR"

    install_default php.ini "$wanted" "$conf/php.ini"
    chmod 0755 "$conf/conf.d"
    chmod 0644 "$conf/php.ini"
    compose_config "$conf/php-fpm.conf" <<EOF
[global]
daemonize = no
error_log = $dir/logs/php-fpm.log
include = $conf/php-fpm.d/*.conf
EOF
    compose_config "$conf/php-fpm.d/www.conf" <<EOF
[www]
user = www-data
group = www-data
listen = $socket
listen.mode = 0666
pm = dynamic
pm.max_children = 32
pm.start_servers = 4
pm.min_spare_servers = 2
pm.max_spare_servers = 8
pm.max_requests = 1000
slowlog = $dir/logs/slow.log
request_slowlog_timeout = 10s
catch_workers_output = yes
clear_env = yes
security.limit_extensions = .php
EOF
}

php_check_config() {
    local cid="$1" config="$ARMILORE_DOCKER_APPS_DIR/${ARMILORE_INSTANCE_NAME:?}/conf/php-fpm.conf"
    [[ $cid == "$(compose_container_id)" ]] || return 1
    docker exec "$cid" php-fpm -y "$config" -t
}

php_reload() {
    local cid="$1" operation="${2:-}" name="${3:-}"
    [[ $cid == "$(compose_container_id)" ]] || return 1
    # A CLI probe alone cannot establish that the FPM master adopted a hot
    # switch. Where procfs is visible, wait for the requested shared object.
    docker exec "$cid" sh -euc '
        kill -USR2 1
        [ -n "$2" ] && grep -Fq /php-fpm /proc/1/maps 2>/dev/null || exit 0
        tries=0
        while [ "$tries" -lt 100 ]; do
            if grep -Fq /php-fpm /proc/1/maps; then
                if grep -Fq "/$2.so" /proc/1/maps; then
                    [ "$1" != extension-install ] || exit 0
                else
                    [ "$1" != extension-uninstall ] || exit 0
                fi
            fi
            tries=$((tries+1))
            sleep 0.1
        done
        echo "PHP-FPM did not apply the switch for $2" >&2
        exit 1
    ' sh "$operation" "$name"
}

case "$1" in
    upgrade) echo 'Use a reviewed rebuild for a patch release, or install a parallel runtime.' >&2; exit 2 ;;
    test|reload)
        cid="$(compose_container_id)"
        php_check_config "$cid"
        if [[ $1 == reload ]]; then
            php_reload "$cid"
        fi ;;
    extensions-list) php_inventory list "$(compose_container_id)" ;;
    extension-install|extension-uninstall) php_change_extension "$1" ;;
    *) container_compose_app "$1" php "conf,logs" ;;
esac
