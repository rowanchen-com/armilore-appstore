#!/usr/bin/env bash
# Render every exact tag on CI without creating services or accessing a registry.
set -euo pipefail
cd "$(dirname "$0")/../apps"
export ARMILORE_ROOT=/opt/armilore
export ARMILORE_INSTANCE_NAME=sample-2 ARMILORE_CONTAINER_NAME=armilore-sample-2
export MYSQL_ROOT_PASSWORD=test-only-password MARIADB_ROOT_PASSWORD=test-only-password
export POSTGRES_PASSWORD=test-only-password MONGO_INITDB_ROOT_PASSWORD=test-only-password
export REDIS_PASSWORD=test-only-password DBX_PASSWORD=test-only-password

for template in */versions/*/docker-compose.yml; do
    directory="${template%/*}"
    export APP_IMAGE_TAG="${directory##*/}"
    expected="$(sed -n 's/^image: "\([^"]*\)"$/\1/p' "$directory/data.yml")"
    test -n "$expected"
    config="$(docker compose -p armilore-sample-2 -f "$template" config --format json)"
    jq -e --arg image "$expected" --arg name "$ARMILORE_CONTAINER_NAME" '
        .services | length == 1 and all(.[];
            .image == $image and .container_name == $name and
            (if .network_mode == "host" then (.ports // [] | length == 0)
             else (.ports | length == 1 and all(.[];
                 .host_ip == "127.0.0.1" and .protocol == "tcp" and
                 (.published | tonumber) == .target))
             end))
    ' <<< "$config" >/dev/null || { echo "Invalid deployment for $template" >&2; exit 1; }
    if grep -Fq '${PHP_FPM_PORT:-9000}' "$template"; then
        config="$(PHP_BIND_HOST=192.0.2.10 PHP_FPM_PORT=9001 ARMILORE_SITES_DIR=/srv/sites \
            docker compose -p armilore-sample-2 -f "$template" config --format json)"
        jq -e '.services[] | (.ports[0] | .host_ip == "192.0.2.10" and (.published | tonumber) == 9001 and .target == 9000)
            and any(.volumes[]; .source == "/srv/sites" and .target == .source)' <<< "$config" >/dev/null
    elif grep -Fq '${OPENRESTY_SITE_DIR:-' "$template"; then
        config="$(OPENRESTY_SITE_DIR=/srv/sites docker compose -p armilore-sample-2 -f "$template" config --format json)"
        jq -e '.services[] | .network_mode == "host" and any(.volumes[]; .source == "/srv/sites" and .target == .source)' \
            <<< "$config" >/dev/null
    fi
done
