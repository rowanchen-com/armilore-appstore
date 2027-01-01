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
        .services | length == 1 and all(.[]; .image == $image and .container_name == $name)
    ' <<< "$config" >/dev/null || { echo "Invalid deployment for $template" >&2; exit 1; }
done
