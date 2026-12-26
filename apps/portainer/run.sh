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
    local port="${ARG_PORT:-9000}"
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
PORTAINER_BIND_HOST=${bind}
PORTAINER_PORT=${port}
TZ=Asia/Shanghai
EOF
}

APP_CATALOG_VERSION="${ARMILORE_APP_VERSION:-2.27.3}"
container_compose_app "$1" portainer "$SCRIPT_DIR/versions/$APP_CATALOG_VERSION/docker-compose.yml" "data"
