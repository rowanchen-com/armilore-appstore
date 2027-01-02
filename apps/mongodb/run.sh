#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port password cache="${ARG_CACHE_SIZE_GB:-auto}"
    local user="${ARG_ROOT_USERNAME:-root}"
    if [[ $action == reconfigure ]]; then
        user="$(compose_setting "$snapshot/.env" MONGO_INITDB_ROOT_USERNAME root)"
    fi
    [[ $user =~ ^[a-zA-Z_][a-zA-Z0-9_-]{0,63}$ ]] || return 2
    local connections="${ARG_MAX_CONNECTIONS:-}" mode="${ARG_PROFILING_MODE:-off}"
    local threshold="${ARG_SLOW_OP_THRESHOLD_MS:-100}" verbosity="${ARG_VERBOSITY:-0}"
    bind="$(compose_bind_host)"
    port="$(compose_port 27017)"
    password="$(compose_password)"
    case "$cache" in auto|0.25|0.5|1|2|4|8|16) ;; *) return 2 ;; esac
    [[ -z $connections || $connections =~ ^[1-9][0-9]{0,5}$ ]] || return 2
    [[ $mode =~ ^(off|slowOp|all)$ && $threshold =~ ^(0|[1-9][0-9]{0,8})$ && $verbosity =~ ^[0-5]$ ]] || return 2

    {
        printf 'storage:\n  dbPath: /data/db\n'
        if [[ $cache != auto ]]; then
            printf '  wiredTiger:\n    engineConfig:\n      cacheSizeGB: %s\n' "$cache"
        fi
        if [[ -n $connections ]]; then
            printf 'net:\n  maxIncomingConnections: %s\n' "$connections"
        fi
        printf 'operationProfiling:\n  mode: "%s"\n  slowOpThresholdMs: %s\n' "$mode" "$threshold"
        printf 'systemLog:\n  verbosity: %s\n' "$verbosity"
    } | compose_config "$dir/conf/mongod.conf"
    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
MONGO_BIND_HOST=$bind
MONGO_PORT=$port
MONGO_INITDB_ROOT_USERNAME=$user
MONGO_INITDB_ROOT_PASSWORD=$password
EOF
}

if [[ $1 == test ]]; then
    cid="$(compose_container_id)"
    exec docker exec --user mongodb "$cid" mongod --config /etc/mongo/mongod.conf --outputConfig >/dev/null
fi

container_compose_app "$1" mongodb "data,conf,configdb"
