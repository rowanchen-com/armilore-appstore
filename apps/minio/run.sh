#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

SCRIPT_DIR="$PWD"

write_env() {
    local env_file="$1"
    local tag="${ARG_TAG:-RELEASE.2025-02-28T09-55-16Z}"
    local bind="${ARG_BIND:-127.0.0.1}"
    local port="${ARG_PORT:-9001}"
    local api_port="${ARG_API_PORT:-9000}"
    local root_user="${ARG_ROOT_USER:-minioadmin}"
    local password=""
    IFS= read -r password || true
    local escaped_pwd="${password//$/\$\$}"
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
MINIO_BIND_HOST=${bind}
MINIO_PORT=${port}
MINIO_API_PORT=${api_port}
MINIO_ROOT_USER=${root_user}
MINIO_ROOT_PASSWORD=${escaped_pwd}
TZ=Asia/Shanghai
EOF
}

APP_CATALOG_VERSION="${ARMILORE_APP_VERSION:-2025.02.28}"
container_compose_app "$1" minio "$SCRIPT_DIR/versions/$APP_CATALOG_VERSION/docker-compose.yml" "data"
