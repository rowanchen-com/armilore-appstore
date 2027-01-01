#!/usr/bin/env bash
set -euo pipefail

write_env() {
    local tag="${ARG_TAG:?Missing image version}"
    [[ $tag =~ ^[0-9]+(\.[0-9]+){2,3}$ && -f versions/$tag/data.yml ]] || return 2
    printf 'APP_IMAGE_TAG=%s\n' "$tag" > "$1"
}

# Copy stock templates from the selected image without starting a second server.
# A subshell keeps the temporary container's cleanup separate from Compose rollback.
web_templates() (
    local dest="$1" image cid='' stage name
    stage="$(mktemp -d "$dest/.templates-XXXXXXXX")"
    trap 'if [[ -n $cid ]]; then docker rm -v "$cid" >/dev/null; fi; rm -rf -- "$stage"' EXIT
    for name in mime.types fastcgi_params; do
        [[ ! -L $dest/$name ]] || exit 1
        if [[ -e $dest/$name ]]; then
            [[ -f $dest/$name && -s $dest/$name ]] || exit 1
            continue
        fi
        if [[ -z $cid ]]; then
            image="$("${candidate[@]}" config --images)"
            [[ -n $image && $image != *$'\n'* && $image != -* ]] || exit 1
            cid="$(docker create --pull=never --network=none "$image")"
        fi
        docker cp "$cid:$template_dir/$name" "$stage/$name"
        [[ ! -L $stage/$name && -f $stage/$name && -s $stage/$name ]] || exit 1
        mv -nT -- "$stage/$name" "$dest/$name"
    done
)

prepare_install() {
    local conf="$dir/conf" runtime="$ARMILORE_DOCKER_DIR/sites-runtime" path
    for path in "$conf"/{sites-available,sites-enabled,custom.d} "$ARMILORE_SITES_DIR" \
        "$ARMILORE_ROOT/panel/cert/sites" "$runtime" "$runtime"/{acme,auth,cache} \
        "$ARMILORE_DOCKER_DIR/run" "$ARMILORE_DOCKER_DIR/run/php"; do
        [[ ! -L $path ]] || return 1
        mkdir -p -- "$path"
    done
    # Workers only need to traverse these shared directories to open known files.
    chmod go+x "$ARMILORE_SITES_DIR" "$runtime" "$runtime/acme" "$runtime/cache"
    chmod 0700 "$ARMILORE_DOCKER_DIR/run"
    chmod 0711 "$ARMILORE_DOCKER_DIR/run/php"
    web_templates "$conf"

    local compression=''
    if [[ $module == brotli ]]; then
        compression='
    brotli on;
    brotli_static on;
    brotli_comp_level 5;
    brotli_min_length 1024;
    brotli_types text/plain text/css text/xml application/json application/javascript application/xml image/svg+xml;'
    fi
    compose_config "$conf/nginx.conf" <<EOF
# Managed by Armilore
user nginx nginx;
worker_processes auto;
error_log $dir/logs/error.log warn;

events {
    worker_connections 10240;
}

http {
    include $conf/mime.types;
    default_type application/octet-stream;
    access_log $dir/logs/access.log;
    sendfile on;
    tcp_nopush on;
    keepalive_timeout 60;
    types_hash_max_size 4096;
    server_names_hash_bucket_size 128;
    client_max_body_size 100m;
    server_tokens off;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types text/plain text/css text/xml application/json application/javascript application/xml image/svg+xml;
$compression

    include $conf/custom.d/*.conf;
    include $conf/sites-enabled/*.conf;
}
EOF
}

web_compose_app() {
    local action="$1" app="$2" template_dir="$3" module="${4:-}"
    case "$action" in
        test|reload)
            local cid config="$ARMILORE_DOCKER_APPS_DIR/${ARMILORE_INSTANCE_NAME:?}/conf/nginx.conf"
            cid="$(compose_container_id)"
            docker exec "$cid" nginx -c "$config" -t
            if [[ $action == reload ]]; then
                docker exec "$cid" nginx -c "$config" -s reload
            fi ;;
        *) container_compose_app "$action" "$app" "conf,logs" ;;
    esac
}
