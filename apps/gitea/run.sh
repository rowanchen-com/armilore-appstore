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
    local port="${ARG_PORT:-3000}"
    local ssh_port="${ARG_SSH_PORT:-2222}"
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
GITEA_BIND_HOST=${bind}
GITEA_PORT=${port}
GITEA_SSH_PORT=${ssh_port}
TZ=Asia/Shanghai
EOF
}

APP_CATALOG_VERSION="${ARMILORE_APP_VERSION:-1.23.5}"
container_compose_app "$1" gitea "$SCRIPT_DIR/versions/$APP_CATALOG_VERSION/docker-compose.yml" "data"
