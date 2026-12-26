#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

SCRIPT_DIR="$PWD"

write_env() {
    local env_file="$1"
    local tag="${ARG_TAG:-$APP_CATALOG_VERSION}"
    local bind="${ARG_BIND:-127.0.0.1}"
    local port="${ARG_PORT:-4224}"
    local password=""
    IFS= read -r password || true

    (( port >= 1 && port <= 65535 )) || { echo "Port out of range (1-65535): $port" >&2; exit 2; }
    [[ $bind =~ ^[0-9a-fA-F:.]+$ ]] || { echo "Invalid bind address: $bind" >&2; exit 2; }

    # Escape $ as $$ for Docker Compose .env interpolation safety
    local escaped_pwd="${password//$/\$\$}"
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
DBX_BIND_HOST=${bind}
DBX_PORT=${port}
DBX_PASSWORD=${escaped_pwd}
TZ=Asia/Shanghai
EOF
}

APP_CATALOG_VERSION="${ARMILORE_APP_VERSION:-}"
if [[ -z $APP_CATALOG_VERSION ]]; then
    for manifest in versions/*/data.yml; do
        if [[ -f $manifest ]] && grep -q '^default:[[:space:]]*true' "$manifest"; then
            folder="${manifest%/*}"
            APP_CATALOG_VERSION="${folder##*/}"
            break
        fi
    done
    APP_CATALOG_VERSION="${APP_CATALOG_VERSION:-0.6.85}"
fi
container_compose_app "$1" dbx "$SCRIPT_DIR/versions/$APP_CATALOG_VERSION/docker-compose.yml" "data,backups,logs"
