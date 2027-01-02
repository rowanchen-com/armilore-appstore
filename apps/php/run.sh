#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh
source ./scripts/extensions.sh
source ./scripts/pie.sh
source ./scripts/fpm.sh

ARMILORE_TAG_SUFFIX=-fpm

write_env() {
    local tag="${ARG_TAG:?Missing image version}"
    local port bind mirror="${ARG_PACKAGE_MIRROR:-default}" note="${ARG_REMARK:-}"
    [[ $tag =~ ^[0-9]+(\.[0-9]+){2,3}$ && -f versions/$tag/data.yml ]] || return 2
    if [[ $action == reconfigure ]]; then
        [[ $tag == "$(compose_setting "$snapshot/.env" APP_IMAGE_TAG '')" ]] ||
            { echo 'Review a rebuild to change the runtime release.' >&2; return 2; }
        ARMILORE_SITES_DIR="$(compose_setting "$snapshot/.env" ARMILORE_SITES_DIR "$ARMILORE_SITES_DIR")"
        if [[ -z ${ARG_PACKAGE_MIRROR:-} ]]; then
            mirror="$(compose_setting "$snapshot/.env" ARMILORE_PACKAGE_MIRROR default)"
        fi
    fi
    validate_sites_dir "$ARMILORE_SITES_DIR" || { echo 'Invalid website directory' >&2; return 2; }
    port="$(compose_port 9000 "${ARG_FPM_PORT:-9000}")"
    bind="$(compose_bind_host)"
    php_mirror_host "$mirror" >/dev/null
    # The panel stores notes with the instance, never interpolate them in Compose.
    (export LC_ALL=C.UTF-8; [[ ${#note} -le 255 && ! $note =~ [[:cntrl:]] ]]) || return 2
    cat > "$1" <<EOF
APP_IMAGE_TAG=$tag
ARMILORE_SITES_DIR=$ARMILORE_SITES_DIR
PHP_BIND_HOST=$bind
PHP_FPM_PORT=$port
ARMILORE_PACKAGE_MIRROR=$mirror
EOF
}

prepare_install() {
    local conf="$dir/conf" run="$ARMILORE_DOCKER_DIR/run" path
    local socket="$run/php/$inst/php-fpm.sock"
    # Linux sockaddr_un reserves one byte for the terminating NUL.
    (( ${#socket} < 108 )) || { echo 'FastCGI socket path too long' >&2; return 2; }
    prepare_sites_dir
    for path in "$conf"/{conf.d,php-fpm.d} "$run" "$run/php" "$run/php/$inst"; do
        [[ ! -L $path ]] || return 1
        mkdir -p -- "$path"
    done
    [[ ! -L $socket && ( ! -e $socket || -S $socket ) ]] || return 1
    # The host-only parent blocks local users. Web workers traverse its bind-mounted child.
    chmod 0700 "$run"
    chmod 0711 "$run/php" "$run/php/$inst"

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
pm.process_idle_timeout = 30s
pm.status_path = /status
pm.status_listen = /root/armilore-fpm-status.sock
request_terminate_timeout = 0
slowlog = $dir/logs/slow.log
request_slowlog_timeout = 10s
catch_workers_output = yes
clear_env = yes
security.limit_extensions = .php
EOF
}

# A legacy host-network template must never load the all-interface TCP pool.
# Preserve any tuned file across migrations and reverse the move on failure.
php_tcp_change='' php_tcp_binding=''
php_prepare_tcp() {
    local pool="$dir/conf/php-fpm.d/tcp.conf" network sites port bind ip
    [[ ! -L $dir/conf && ! -L $dir/conf/php-fpm.d ]] || return 1
    local path
    for path in "$pool" "$pool.disabled"; do
        [[ ! -L $path && ( ! -e $path || -f $path ) ]] || return 1
    done
    [[ ! -e $pool || ! -e $pool.disabled ]] || { echo 'Conflicting TCP pool files' >&2; return 1; }
    sites="$(compose_setting "$next" ARMILORE_SITES_DIR "$ARMILORE_ROOT/sites")"
    validate_sites_dir "$sites" || return 2
    port="$(compose_setting "$next" PHP_FPM_PORT '')"
    network="$("${candidate[@]}" config | awk '$1 == "network_mode:" { print $2 }')"
    if [[ -n $network && $network != bridge ]]; then
        if [[ $network != host || -n $port || $action == install || ( $action == reconfigure && -z $php_layer_target ) ]]; then
            echo 'Use a bridge network with a published PHP-FPM port.' >&2
            return 2
        fi
        if [[ -e $pool ]]; then
            [[ $action == rollback ]] || return 1
            php_tcp_change=disabled
            mv -T -- "$pool" "$pool.disabled"
        fi
        return 0
    fi
    port="$(compose_port 9000 "${port:-9000}")"
    bind="$(compose_setting "$next" PHP_BIND_HOST 127.0.0.1)"
    ip="${bind#[}"
    ip="${ip%]}"
    [[ "$(compose_bind_host "$ip")" == "$bind" ]] || return 2
    php_tcp_binding="$ip|$port"
    if [[ -e $pool ]]; then return 0; fi
    if [[ -e $pool.disabled ]]; then
        php_tcp_change=enabled
        mv -T -- "$pool.disabled" "$pool"
        return 0
    fi
    php_tcp_change=created
    compose_config "$pool" <<'EOF'
[tcp]
user = www-data
group = www-data
listen = 0.0.0.0:9000
pm = ondemand
pm.process_idle_timeout = 30s
pm.max_children = 8
pm.max_requests = 1000
catch_workers_output = yes
clear_env = yes
security.limit_extensions = .php
EOF
}

php_restore_tcp() {
    local pool="$dir/conf/php-fpm.d/tcp.conf" from to
    [[ ! -L $dir/conf && ! -L $dir/conf/php-fpm.d && ! -L $pool && ! -L $pool.disabled ]] || return 1
    case "$php_tcp_change" in
        created) rm -f -- "$pool"; return ;;
        enabled) from="$pool"; to="$pool.disabled" ;;
        disabled) from="$pool.disabled"; to="$pool" ;;
        *) return 1 ;;
    esac
    # A signal may arrive after the change was recorded, before the rename.
    if [[ ! -e $from ]]; then [[ -f $to ]]; return; fi
    [[ -f $from && ! -e $to ]] && mv -T -- "$from" "$to"
}

php_verify_tcp() {
    local cid="$1" published
    [[ -n $php_tcp_binding ]] || return 0
    published="$(docker inspect --type container --format \
        '{{range index .HostConfig.PortBindings "9000/tcp"}}{{.HostIp}}|{{.HostPort}}{{println}}{{end}}' "$cid")" || return 1
    [[ $published == "$php_tcp_binding" ]] || { echo 'Unexpected PHP-FPM port or bind address' >&2; return 1; }
}

php_check_config() {
    local cid="$1" config="$ARMILORE_DOCKER_APPS_DIR/${ARMILORE_INSTANCE_NAME:?}/conf/php-fpm.conf"
    [[ $cid == "$(compose_container_id)" ]] || return 1
    php_validate_settings "$cid" || return 1
    local diagnostics
    if ! diagnostics="$(docker exec "$cid" php-fpm -y "$config" -t 2>&1)" ||
        grep -Eiq 'PHP (Startup|Parse error|Fatal error|Warning):|syntax error' <<< "$diagnostics"; then
        printf '%s\n' "$diagnostics" >&2
        return 1
    fi
}

php_reload() {
    local cid="$1" operation="${2:-}" name="${3:-}" since
    [[ $cid == "$(compose_container_id)" ]] || return 1
    # FPM timestamps have one-second precision. The new master must report
    # a start time later than any response from the previous generation.
    since="$(date +%s)" || return 1
    sleep 1
    # A CLI probe alone cannot establish that the FPM master adopted a hot
    # switch. Where procfs is visible, wait for the requested shared object.
    docker exec "$cid" sh -euc '
        kill -USR2 1
        [ -n "$2" ] && grep -Fq /php-fpm /proc/1/maps 2>/dev/null || exit 0
        tries=0
        while [ "$tries" -lt 100 ]; do
            if grep -Fq /php-fpm /proc/1/maps; then
                complete=1
                IFS=,
                for module in $2; do
                    if grep -Fq "/$module.so" /proc/1/maps; then
                        [ "$1" != extension-uninstall ] || complete=0
                    else
                        [ "$1" = extension-uninstall ] || complete=0
                    fi
                done
                [ "$complete" = 0 ] || exit 0
            fi
            tries=$((tries+1))
            sleep 0.1
        done
        echo "PHP-FPM did not apply the switch for $2" >&2
        exit 1
    ' sh "$operation" "$name" || return 1
    php_fpm_status "$cid" "$since" >/dev/null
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
    extension-install|extension-uninstall|extensions-apply) php_change_extension "$1" ;;
    fpm-status)
        [[ ${ARMILORE_WORKBENCH:-0} == 1 ]] || exit 2
        php_fpm_status "$(compose_container_id)" ;;
    *) container_compose_app "$1" php "conf,logs" ;;
esac
