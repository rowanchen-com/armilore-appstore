#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local env_file="$1"
    local tag="${ARG_TAG:?Missing image tag}"
    local bind
    bind="$(compose_bind_host)"
    local port="${ARG_PORT:-3306}"
    (( port >= 1 && port <= 65535 )) || { echo "Port out of range (1-65535): $port" >&2; return 2; }
    local root_pwd
    IFS= read -r root_pwd || { echo 'Missing database initialization password' >&2; return 2; }
    [[ $root_pwd =~ ^[A-Za-z0-9_!@%+=.:-]{8,128}$ ]] || { echo 'Invalid database initialization password' >&2; return 2; }
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
MYSQL_BIND_HOST=${bind}
MYSQL_PORT=${port}
MYSQL_ROOT_PASSWORD=${root_pwd}
MYSQL_DATABASE=${ARG_DATABASE:-}
TZ=${ARG_TIMEZONE:-Asia/Shanghai}
EOF
}

container_compose_app "$1" mysql-docker "data,conf" mysql
