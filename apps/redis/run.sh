#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port password aof
    local memory="${ARG_MEMORY:-256}" policy="${ARG_MAXMEMORY_POLICY:-noeviction}"
    local clients="${ARG_MAXCLIENTS:-10000}" hz="${ARG_HZ:-10}"
    local threshold="${ARG_SLOWLOG_LOG_SLOWER_THAN:-10000}" entries="${ARG_SLOWLOG_MAX_LEN:-128}"
    bind="$(compose_bind_host)"
    port="$(compose_port 6379)"
    password="$(compose_password)"
    [[ $memory =~ ^[1-9][0-9]{0,5}$ ]] || return 2
    [[ $clients =~ ^[1-9][0-9]{0,5}$ && $hz =~ ^([1-9][0-9]?|[1-4][0-9]{2}|500)$ ]] || return 2
    [[ $threshold =~ ^(-1|0|[1-9][0-9]{0,9})$ && $entries =~ ^(0|[1-9][0-9]{0,5})$ ]] || return 2
    case "$policy" in noeviction|volatile-lru|allkeys-lru|allkeys-lfu|volatile-ttl) ;; *) return 2 ;; esac
    case "${ARG_PERSISTENCE:-aof}" in
        aof) aof=yes ;;
        rdb) aof=no ;;
        *) return 2 ;;
    esac

    compose_config "$dir/conf/redis.conf" <<EOF
dir /data
protected-mode yes
maxmemory ${memory}mb
maxmemory-policy $policy
databases 16
timeout 0
tcp-keepalive 300
maxclients $clients
slowlog-log-slower-than $threshold
slowlog-max-len $entries
hz $hz
save 3600 1 300 100 60 10000
appendonly $aof
appendfsync everysec
EOF
    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
REDIS_BIND_HOST=$bind
REDIS_PORT=$port
REDIS_PASSWORD=$password
EOF
}

container_compose_app "$1" redis "data,conf"
