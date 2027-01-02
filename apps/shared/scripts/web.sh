#!/usr/bin/env bash
set -euo pipefail
source ../shared/scripts/web-modules.sh
source ../shared/scripts/web-guard.sh

write_env() {
    local tag="${ARG_TAG:?Missing image version}"
    [[ $tag =~ ^[0-9]+(\.[0-9]+){2,3}$ && -f versions/$tag/data.yml ]] || return 2
    local site="${ARG_SITE_DIR:-$ARMILORE_ROOT/sites}"
    if [[ $site == '${ARMILORE_ROOT}/sites' ]]; then site="$ARMILORE_ROOT/sites"; fi
    if [[ $action == reconfigure ]]; then
        site="$(compose_setting "$snapshot/.env" OPENRESTY_SITE_DIR "$ARMILORE_ROOT/sites")"
    fi
    validate_sites_dir "$site" || { echo 'Invalid website directory' >&2; return 2; }
    compose_port 80 "${ARG_HTTP_PORT:-80}" >/dev/null
    compose_port 443 "${ARG_HTTPS_PORT:-443}" >/dev/null
    compose_bind_host "${ARG_BIND:-0.0.0.0}" >/dev/null
    ARMILORE_SITES_DIR="$site"
    cat > "$1" <<EOF
APP_IMAGE_TAG=$tag
OPENRESTY_HTTP_PORT=${ARG_HTTP_PORT:-80}
OPENRESTY_HTTPS_PORT=${ARG_HTTPS_PORT:-443}
OPENRESTY_BIND_HOST=${ARG_BIND:-0.0.0.0}
OPENRESTY_SITE_DIR=$site
EOF
    [[ ${ARG_HTTP_PORT:-80} != "${ARG_HTTPS_PORT:-443}" ]] || { echo 'HTTP and HTTPS require distinct ports' >&2; return 2; }
}

# Copy stock templates from the selected image without starting a second server.
# A subshell keeps the temporary container's cleanup separate from Compose rollback.
web_templates() (
    local image cid='' name
    trap 'if [[ -n $cid ]]; then docker rm -v "$cid" >/dev/null; fi' EXIT
    for name in mime.types fastcgi_params; do
        [[ ! -L $conf/$name ]] || exit 1
        if [[ -e $conf/$name ]]; then
            [[ -f $conf/$name && -s $conf/$name ]] || exit 1
            continue
        fi
        if [[ -z $cid ]]; then
            image="$("${candidate[@]}" config --images)"
            [[ -n $image && $image != *$'\n'* && $image != -* ]] || exit 1
            cid="$(docker create --pull=never --network=none "$image")"
        fi
        docker cp "$cid:$template_dir/$name" "$web_stage/$name"
        [[ ! -L $web_stage/$name && -f $web_stage/$name && -s $web_stage/$name ]] || exit 1
    done
)

prepare_install() {
    local conf="$dir/conf" runtime="$ARMILORE_DOCKER_DIR/sites-runtime" path
    [[ ! -L $conf ]] || return 1
    prepare_sites_dir
    for path in "$conf"/{sites-available,sites-enabled,custom.d} \
        "$ARMILORE_ROOT/panel/cert/sites" "$runtime" "$runtime"/{acme,auth,cache} \
        "$ARMILORE_DOCKER_DIR/run" "$ARMILORE_DOCKER_DIR/run/php"; do
        [[ ! -L $path ]] || return 1
        mkdir -p -- "$path"
    done
    # Workers only need to traverse these shared directories to open known files.
    chmod 0755 "$conf"
    chmod go+x "$runtime" "$runtime/acme" "$runtime/cache"
    chmod 0700 "$ARMILORE_DOCKER_DIR/run"
    chmod 0711 "$ARMILORE_DOCKER_DIR/run/php"
}

web_default_config() {
    cat <<EOF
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
    client_header_buffer_size 32k;
    client_body_buffer_size 16k;
    client_max_body_size 100m;
    server_tokens off;

    proxy_connect_timeout 60s;
    proxy_read_timeout 60s;
    proxy_send_timeout 60s;

    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types text/plain text/css text/xml application/json application/javascript application/xml image/svg+xml;

    include $conf/custom.d/*.conf;
    include $conf/sites-enabled/*.conf;
}
EOF
}

# Older standalone configurations can still be tested and reloaded without
# opting into the managed status server or the module include.
web_managed_main() {
    local file="$conf/nginx.conf"
    [[ -s $file && -f $file && ! -L $file ]] &&
        { grep -Fxq '# Managed by Armilore' "$file" || grep -Fq "include $conf/armilore-http.conf;" "$file"; }
}

# Preserve edited tuning values on module switches. Only suspend complete,
# individual HTTP directives. Any incompatible custom include fails nginx -t.
web_stage_main() {
    local original="$conf/nginx.conf"
    if [[ ! -e $original && $action == install ]]; then
        original="$web_stage/default.conf"
        web_default_config >"$original"
    fi
    [[ -s $original ]] || { echo 'Missing web configuration' >&2; return 1; }
    awk -v conf="$conf" -v dynamic="$module_dir" -v brotli="$brotli" '
        BEGIN {
            http_file = conf "/armilore-http.conf;"
            modules = conf "/modules-enabled/*.conf;"
            disabled = "# Armilore disabled: "
        }
        NR == FNR {
            if ($0 == "# Managed by Armilore") managed = 1
            if ($1 == "include" && $2 == http_file) has_http = 1
            if ($1 == "include" && $2 == modules) has_modules = 1
            if ($0 ~ /^[[:space:]]*brotli(_[a-z_]+)?[[:space:]]/ || index($0, disabled) == 1) has_brotli = 1
            next
        }
        FNR == 1 {
            if (!managed && (!has_http || (dynamic && !has_modules))) {
                if (!has_http) print "Add include " http_file " inside the custom http block" >"/dev/stderr"
                if (dynamic && !has_modules) print "Add include " modules " at the top of nginx.conf" >"/dev/stderr"
                exit 1
            }
            if (dynamic && !has_modules) print "include " modules
        }
        /^[[:space:]]*http[[:space:]]*\{[[:space:]]*(#.*)?$/ {
            print
            if (!has_http) print "    include " http_file
            depth = 1
            found = 1
            next
        }
        depth {
            if (depth == 1 && brotli == "off" &&
                $0 ~ /^[[:space:]]*brotli(_[a-z_]+)?[[:space:]]+[^;#]+;[[:space:]]*(#.*)?$/) $0 = disabled $0
            if (depth == 1 && brotli == "on" && index($0, disabled) == 1 &&
                substr($0, length(disabled)+1) ~ /^[[:space:]]*brotli(_[a-z_]+)?[[:space:]]/) $0 = substr($0, length(disabled)+1)
            line = $0
            sub(/#.*/, "", line)
            depth += gsub(/\{/, "", line)
            depth -= gsub(/\}/, "", line)
            if (depth == 0 && brotli == "on" && !has_brotli) {
                print "    brotli on;"
                print "    brotli_static on;"
                print "    brotli_comp_level 5;"
                print "    brotli_min_length 1024;"
                print "    brotli_types text/plain text/css text/xml application/json application/javascript application/xml image/svg+xml;"
            }
        }
        { print }
        END { if (!found && !has_http) exit 1 }
    ' "$original" "$original" >"$web_stage/nginx.conf"
}

# Preflight the candidate with its real bind mounts, without starting a server.
# Workbench writes use the running, ownership-checked container instead.
web_run() {
    if [[ -n $web_cid ]]; then
        docker exec -i "$web_cid" "$@"
    else
        "${candidate[@]}" run --rm --no-deps --pull never -T --entrypoint "$1" "$service_name" "${@:2}"
    fi
}

web_lock() {
    local path
    for path in "$ARMILORE_DOCKER_DIR" "$ARMILORE_DOCKER_APPS_DIR" "$dir" "$conf"; do
        [[ -d $path && ! -L $path ]] || return 1
    done
    exec {web_lock_fd}<"$dir"
    flock -w 10 "$web_lock_fd"
    for path in "$conf/modules-enabled" "$conf/sites-enabled" "$conf/custom.d"; do
        [[ ! -L $path && ( ! -e $path || -d $path ) ]] || return 1
    done
    for path in "$conf/"{nginx.conf,armilore-http.conf,.https-guard.json,.https-guard.crt,.https-guard.key} \
        "$conf/modules-enabled/armilore.conf"; do
        [[ ! -L $path && ( ! -e $path || -f $path ) ]] || return 1
    done
}

# Each published basename is unique. Back up only the files being changed,
# outside the mounted configuration, and replace through same-filesystem renames.
web_publish() {
    local rel="$1" name="${1##*/}" dest="$conf/$1"
    local staged="$web_stage/$name"
    [[ ! -L $dest && ! -L ${dest%/*} && ( ! -e $dest || -f $dest ) ]] || return 1
    if [[ -e $dest ]]; then
        if [[ -e $staged ]] && cmp -s -- "$staged" "$dest"; then return 0; fi
        cp -p -- "$dest" "$web_stage/old-$name"
        if [[ -e $staged ]]; then chmod --reference="$dest" "$staged"; fi
    elif [[ ! -e $staged ]]; then
        return 0
    elif [[ $name == *.conf || $name == mime.types || $name == fastcgi_params ]]; then
        chmod 0644 "$staged"
    fi
    if [[ $name == .https-guard.key || $name == .https-guard.json ]]; then chmod 0600 "$staged"; fi
    web_changed+=("$rel")
    if [[ -e $staged ]]; then
        mv -fT -- "$staged" "$dest"
    else
        rm -- "$dest"
    fi
}

finish_deploy() {
    local code="$1" rel old restored=1
    [[ -n $web_stage ]] || return 0
    if (( code != 0 )); then
        for rel in "${web_changed[@]}"; do
            old="$web_stage/old-${rel##*/}"
            if [[ -L $conf || -L $conf/${rel%/*} ]]; then
                restored=0
            elif [[ -e $old ]]; then
                mv -fT -- "$old" "$conf/$rel" || restored=0
            else
                rm -f -- "$conf/$rel" || restored=0
            fi
        done
        if (( web_reloading && restored )); then
            [[ $(compose_container_id) == "$web_cid" ]] &&
                docker exec "$web_cid" nginx -t -c "$conf/nginx.conf" &&
                docker exec "$web_cid" nginx -c "$conf/nginx.conf" -s reload || restored=0
            if (( restored )) && [[ -n $previous_generation ]]; then
                web_wait_generation "$previous_generation" || restored=0
            fi
        fi
    fi
    if (( restored )); then
        rm -rf -- "$web_stage"
    else
        echo "[rollback] web configuration recovery failed. Inspect $web_stage" >&2
        return 1
    fi
}

# Check only the file headers in nginx -T. The remaining output can contain
# credentials and must never be copied into task logs.
web_check_config() {
    if ! web_run nginx -t -c "$conf/nginx.conf"; then
        if (( anti || reject )); then
            echo "Check for an existing default HTTPS server on port $web_https before enabling the guard." >&2
        fi
        return 1
    fi
    web_run nginx -T -c "$conf/nginx.conf" 2>/dev/null |
        awk -v conf="$conf" -v dynamic="$module_dir" -v guard="$((anti || reject))" '
            /^# configuration file / { included[$0] = 1 }
            function check(path) {
                if (!included["# configuration file " conf "/" path ":"]) {
                    print "The active configuration does not include " conf "/" path >"/dev/stderr"
                    missing = 1
                }
            }
            END {
                check("armilore-http.conf")
                if (dynamic) check("modules-enabled/armilore.conf")
                if (guard) check("sites-enabled/00-default-https.conf")
                exit missing
            }
        '
}

# The shared Compose transaction invokes this for install, image changes,
# recovery and rebuild. Its EXIT handler restores the files before the old image.
prepare_deploy() {
    local brotli=keep name
    web_lock
    if [[ -n $web_cid ]]; then
        web_listeners "$dir/.env"
    else
        web_listeners "$next"
    fi
    if [[ -n $web_cid ]]; then [[ $(compose_container_id) == "$web_cid" ]] || return 1; fi
    if [[ $action == upgrade && $old_state == running ]]; then
        previous_cid="$(compose_container_id)"
    fi
    web_stage="$(mktemp -d "$dir/.armilore-web-XXXXXXXX")"
    generation="${web_stage##*-}"
    if [[ $action == install ]]; then
        web_templates
        for name in mime.types fastcgi_params; do
            if [[ -e $web_stage/$name ]]; then
                [[ ! -e $conf/$name ]] || return 1
                web_publish "$name"
            fi
        done
    fi
    mkdir -p -- "$conf/sites-enabled"
    web_stage_http
    if [[ -n $module_dir && ( -z $web_cid || $action == modules-apply || ! -f $conf/modules-enabled/armilore.conf ) ]]; then
        mkdir -p -- "$conf/modules-enabled"
        web_stage_modules
    fi
    if [[ $action != reload || ! -f $conf/armilore-http.conf ]]; then web_stage_main; fi
    if [[ -e $web_stage/armilore.conf ]]; then web_publish modules-enabled/armilore.conf; fi
    if [[ -z $web_cid || $action == https-guard-set ]]; then web_stage_guard; fi
    web_publish armilore-http.conf
    if [[ -e $web_stage/nginx.conf ]]; then web_publish nginx.conf; fi
    web_publish .https-guard.json
    web_check_config
}

# A successful HUP does not imply the new listeners could bind. Ask a
# worker to confirm the new generation, including after a Compose replacement.
web_wait_generation() {
    local deadline=$((SECONDS + 8))
    until [[ $(web_status_request generation) == "$1" ]]; do
        (( SECONDS < deadline )) || { echo 'Web server did not adopt the new configuration' >&2; return 1; }
        sleep 0.2
    done
    [[ $(compose_container_id) == "$web_cid" ]]
}

verify_deploy() {
    if [[ -z $web_cid ]]; then web_cid="$(compose_container_id)"; fi
    # Compose can keep the running service when an upgrade resolves to the
    # same image and definition. It still needs to read the new configuration.
    if [[ $web_cid == "$previous_cid" ]]; then
        docker exec "$web_cid" nginx -c "$conf/nginx.conf" -s reload >&2
    fi
    web_wait_generation "$generation"
}

web_apply() (
    trap 'code=$?; trap - EXIT; trap "" TERM INT; set +e; finish_deploy "$code"; exit "$code"' EXIT
    trap 'exit 143' TERM INT
    prepare_deploy >&2
    [[ $(compose_container_id) == "$web_cid" ]] || exit 1
    web_reloading=1
    docker exec "$web_cid" nginx -c "$conf/nginx.conf" -s reload >&2
    verify_deploy
    if [[ $action == https-guard-set ]]; then web_guard_json; fi
)

web_compose_app() {
    local action="$1" app="$2" template_dir="$3" module_dir="${4:-}"
    local instance="${ARMILORE_INSTANCE_NAME:-$app}"
    [[ $instance =~ ^[a-z0-9][a-z0-9_-]{0,63}$ && $ARMILORE_ROOT =~ ^/[a-zA-Z0-9._/-]+$ &&
       ! $ARMILORE_ROOT =~ (^|/)\.{1,2}(/|$) ]] || return 2
    local dir="$ARMILORE_DOCKER_APPS_DIR/$instance"
    local conf="$dir/conf" web_cid='' web_stage='' web_changed=() web_reloading=0 web_lock_fd generation
    local anti reject redirect previous_cid='' previous_generation='' web_http web_https web_host
    local -x ARMILORE_INSTANCE_NAME="$instance"
    case "$action" in
        test|reload|modules-list|modules-apply|status-metrics|https-guard-get|https-guard-set)
            web_cid="$(compose_container_id)"
            case "$action" in
                status-metrics) web_metrics ;;
                modules-list) web_lock; web_modules list ;;
                modules-apply) [[ -n $module_dir ]] || return 2; web_apply ;;
                https-guard-get) web_lock; web_read_guard; web_guard_json ;;
                https-guard-set) web_apply ;;
                reload)
                    if [[ -f $conf/armilore-http.conf ]] || web_managed_main; then
                        web_apply
                    else
                        web_lock
                        docker exec "$web_cid" nginx -t -c "$conf/nginx.conf"
                        docker exec "$web_cid" nginx -c "$conf/nginx.conf" -s reload
                    fi ;;
                test) web_lock; docker exec "$web_cid" nginx -t -c "$conf/nginx.conf" ;;
            esac ;;
        start|restart)
            container_compose_app "$action" "$app" "conf,logs"
            if [[ ! -f $conf/armilore-http.conf ]] && web_managed_main; then
                web_cid="$(compose_container_id)"
                web_apply
            fi ;;
        *) container_compose_app "$action" "$app" "conf,logs" ;;
    esac
}
