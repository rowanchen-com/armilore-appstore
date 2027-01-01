#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local port memory="${ARG_MEMORY:-256}" threads="${ARG_THREADS:-4}"
    local connections="${ARG_MAX_CONNECTIONS:-1024}"
    port="$(compose_port 11211)"
    [[ $memory =~ ^[1-9][0-9]{0,5}$ && $threads =~ ^(1|2|4|8|16)$ ]] || return 2
    [[ $connections =~ ^(256|512|1024|2048|4096)$ ]] || return 2

    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
MEMCACHED_PORT=$port
MEMCACHED_MEMORY=$memory
MEMCACHED_THREADS=$threads
MEMCACHED_MAX_CONNECTIONS=$connections
EOF
}

container_compose_app "$1" memcached ""
