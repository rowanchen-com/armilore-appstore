#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh

write_env() {
    local bind port password
    local connections="${ARG_MAX_CONNECTIONS:-100}" buffers="${ARG_SHARED_BUFFERS:-128MB}"
    bind="$(compose_bind_host)"
    port="$(compose_port 5432)"
    password="$(compose_password)"
    [[ $connections =~ ^[1-9][0-9]{1,3}$ && $buffers =~ ^((64|128|256|512)MB|[124]GB)$ ]] || return 2

    compose_config "$dir/conf/postgresql.conf" <<EOF
listen_addresses = '*'
password_encryption = 'scram-sha-256'
max_connections = $connections
shared_buffers = '$buffers'
EOF
    cat > "$1" <<EOF
APP_IMAGE_TAG=${ARG_TAG:?Missing image tag}
POSTGRES_BIND_HOST=$bind
POSTGRES_PORT=$port
POSTGRES_PASSWORD=$password
EOF
}

if [[ $1 == test ]]; then
    cid="$(compose_container_id)"
    exec docker exec --user postgres "$cid" sh -uc '
        exec postgres -D "$PGDATA" \
            -c config_file=/etc/postgresql/postgresql.conf \
            -c hba_file="$PGDATA/pg_hba.conf" \
            -c ident_file="$PGDATA/pg_ident.conf" \
            -C port >/dev/null
    '
fi

container_compose_app "$1" postgresql "data,conf"
