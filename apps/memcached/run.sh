#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port memory="${ARG_MEMORY:-256}" threads="${ARG_THREADS:-4}"
    bind="$(compose_bind_host)"
    local connections="${ARG_MAX_CONNECTIONS:-1024}" item="${ARG_MAX_ITEM_SIZE:-1m}"
    port="$(compose_port 11211)"
    [[ $memory =~ ^[1-9][0-9]{0,5}$ && $threads =~ ^(1|2|4|8|16)$ ]] || return 2
    [[ $connections =~ ^(256|512|1024|2048|4096)$ ]] || return 2
    [[ $item =~ ^(512k|([1248]|16|32|64|128)m)$ ]] || return 2

    # Keep the original variables for user-edited templates based on the old recipe.
    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
MEMCACHED_PORT=$port
MEMCACHED_BIND_HOST=$bind
MEMCACHED_MEMORY=$memory
MEMCACHED_THREADS=$threads
MEMCACHED_MAX_CONNECTIONS=$connections
MEMCACHED_MAX_ITEM_SIZE=$item
EOF
}

# Seed a new configuration from the candidate .env, including upgrades from
# the old command-line template. Never source project files or reset tuning.
prepare_deploy() {
    local conf="$dir/conf" config memory connections threads item
    [[ $action == install || $action == upgrade || $action == reconfigure ]] || return 0
    [[ ! -L $conf && ! -L $conf/memcached.conf ]] || return 1
    if [[ ! -e $conf/memcached.conf ]]; then
        memory="$(sed -n 's/^MEMCACHED_MEMORY=//p' "$next")"
        connections="$(sed -n 's/^MEMCACHED_MAX_CONNECTIONS=//p' "$next")"
        threads="$(sed -n 's/^MEMCACHED_THREADS=//p' "$next")"
        item="$(sed -n 's/^MEMCACHED_MAX_ITEM_SIZE=//p' "$next")"
        if [[ -z $item && $memory == 1 ]]; then item=512k; fi
        printf -v config -- '-m %s\n-c %s\n-t %s\n-I %s' "$memory" "$connections" "$threads" "${item:-1m}"
        bash ./scripts/launch.sh --check --stdin <<< "$config"
        compose_config "$conf/memcached.conf" <<< "$config"
    else
        [[ -f $conf/memcached.conf ]] || return 1
        bash ./scripts/launch.sh --check --stdin < "$conf/memcached.conf"
    fi
    compose_config "$conf/launch.sh" < ./scripts/launch.sh
    cmp -s ./scripts/launch.sh "$conf/launch.sh" || {
        echo 'Unexpected Memcached startup script in configuration directory' >&2
        return 1
    }
}

if [[ $1 == test ]]; then
    cid="$(compose_container_id)"
    exec docker exec "$cid" /bin/bash /etc/memcached/launch.sh --check
fi

container_compose_app "$1" memcached "conf"
