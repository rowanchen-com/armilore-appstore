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
    local port="${ARG_PORT:-3307}"
    local root_pwd
    IFS= read -r root_pwd || { echo 'Missing database initialization password' >&2; return 2; }
    [[ $root_pwd =~ ^[A-Za-z0-9_!@%+=.:-]{8,128}$ ]] || { echo 'Invalid database initialization password' >&2; return 2; }
    cat > "$env_file" <<EOF
APP_IMAGE_TAG=${tag}
MARIADB_BIND_HOST=${bind}
MARIADB_PORT=${port}
MARIADB_ROOT_PASSWORD=${root_pwd}
TZ=Asia/Shanghai
EOF
}

APP_CATALOG_VERSION="${ARMILORE_APP_VERSION:-11.4.5}"
container_compose_app "$1" mariadb-docker "$SCRIPT_DIR/versions/$APP_CATALOG_VERSION/docker-compose.yml" "data conf" "mariadb"
