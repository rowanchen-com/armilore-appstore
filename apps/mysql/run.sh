#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port password
    local pool="${ARG_INNODB_BUFFER_POOL_SIZE:-256M}" database="${ARG_DATABASE:-}"
    local timezone="${ARG_TIMEZONE:-Asia/Shanghai}"
    bind="$(compose_bind_host)"
    port="$(compose_port 3306)"
    password="$(compose_password)"
    [[ $pool =~ ^(128M|256M|512M|1G|2G|4G)$ && $timezone =~ ^[A-Za-z_/]+$ ]] || return 2
    [[ -z $database || $database =~ ^[A-Za-z][A-Za-z0-9_]{0,63}$ ]] || return 2

    compose_config "$dir/conf/my.cnf" <<EOF
[mysqld]
character_set_server = utf8mb4
collation_server = utf8mb4_unicode_ci
innodb_buffer_pool_size = $pool
max_allowed_packet = 64M
EOF
    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
MYSQL_BIND_HOST=$bind
MYSQL_PORT=$port
MYSQL_ROOT_PASSWORD=$password
MYSQL_DATABASE=$database
TZ=$timezone
EOF
}

if [[ $1 == test ]]; then
    cid="$(compose_container_id)"
    exec docker exec --user mysql "$cid" mysqld --validate-config
fi

container_compose_app "$1" mysql "data,conf"
