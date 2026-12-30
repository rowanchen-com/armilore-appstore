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
    local port="${ARG_PORT:-4224}"
    local password=""
    IFS= read -r password || true

    (( port >= 1 && port <= 65535 )) || { echo "Port out of range (1-65535): $port" >&2; exit 2; }

    # Escape $ as $$ for Docker Compose .env interpolation safety
    local escaped_pwd="${password//$/\$\$}"
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
DBX_BIND_HOST=${bind}
DBX_PORT=${port}
DBX_PASSWORD=${escaped_pwd}
TZ=${ARG_TIMEZONE:-Asia/Shanghai}
EOF
}

container_compose_app "$1" dbx "data,backups,logs"
