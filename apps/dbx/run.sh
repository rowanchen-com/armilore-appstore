#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port password='' timezone="${ARG_TIMEZONE:-Asia/Shanghai}"
    bind="$(compose_bind_host)"
    port="$(compose_port 4224)"
    [[ $timezone =~ ^[A-Za-z_/]+$ ]] || return 2
    IFS= read -r password || true
    if [[ -n $password || $bind != 127.0.0.1 ]]; then
        password="$(compose_password <<< "$password")"
    fi

    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
DBX_BIND_HOST=$bind
DBX_PORT=$port
DBX_PASSWORD=$password
TZ=$timezone
EOF
}

container_compose_app "$1" dbx "data,backups,logs"
