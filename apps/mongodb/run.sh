#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port password cache="${ARG_CACHE_SIZE_GB:-auto}"
    bind="$(compose_bind_host)"
    port="$(compose_port 27017)"
    password="$(compose_password)"
    case "$cache" in auto|0.25|0.5|1|2|4|8|16) ;; *) return 2 ;; esac

    {
        printf 'storage:\n  dbPath: /data/db\n'
        if [[ $cache != auto ]]; then
            printf '  wiredTiger:\n    engineConfig:\n      cacheSizeGB: %s\n' "$cache"
        fi
    } | compose_config "$dir/conf/mongod.conf"
    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
MONGO_BIND_HOST=$bind
MONGO_PORT=$port
MONGO_INITDB_ROOT_PASSWORD=$password
EOF
}

if [[ $1 == test ]]; then
    cid="$(compose_container_id)"
    exec docker exec --user mongodb "$cid" mongod --config /etc/mongo/mongod.conf --outputConfig >/dev/null
fi

container_compose_app "$1" mongodb "data,conf,configdb"
