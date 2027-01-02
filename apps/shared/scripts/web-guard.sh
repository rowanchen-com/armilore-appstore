#!/usr/bin/env bash
set -euo pipefail

# The socket lives in the container's private tmpfs and disappears on stop.
# Read it via the pinned local Docker process, even with a long install root.
web_status_request() {
    local pid socket
    pid="$(docker inspect --type container --format '{{.State.Pid}}' "$web_cid")" || return 1
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
    socket="/proc/$pid/root/dev/shm/armilore-status.sock"
    [[ -S $socket && ! -L $socket ]] || return 1
    curl --disable --noproxy '*' --unix-socket "$socket" --max-filesize 4096 \
        --fail --silent --max-time 2 "http://localhost/$1"
}

web_metrics() {
    local raw
    raw="$(web_status_request nginx_status)" || {
        echo 'Local status endpoint unavailable. Reload the managed configuration first.' >&2
        return 1
    }
    awk '
        NR == 1 && NF == 3 && $1 == "Active" && $2 == "connections:" { a = $3 }
        NR == 2 && $1 == "server" && $2 == "accepts" && $3 == "handled" && $4 == "requests" { header = 1 }
        NR == 3 && NF == 3 { b = $1; c = $2; d = $3 }
        NR == 4 && NF == 6 && $1 == "Reading:" && $3 == "Writing:" && $5 == "Waiting:" { e = $2; f = $4; g = $6 }
        END {
            if (NR != 4 || !header || a !~ /^[0-9]+$/ || b !~ /^[0-9]+$/ || c !~ /^[0-9]+$/ ||
                d !~ /^[0-9]+$/ || e !~ /^[0-9]+$/ || f !~ /^[0-9]+$/ || g !~ /^[0-9]+$/) exit 1
            printf "{\"active\":%s,\"accepts\":%s,\"handled\":%s,\"requests\":%s,\"reading\":%s,\"writing\":%s,\"waiting\":%s}\n", a,b,c,d,e,f,g
        }
    ' <<<"$raw"
}

web_guard_json() {
    local bool=(false true)
    printf '{"anti_hijack":%s,"reject_default_handshake":%s,"custom_port_redirect":%s}\n' \
        "${bool[anti]}" "${bool[reject]}" "${bool[redirect]}"
}

web_guard_flag() {
    case "$1" in
        0|false) printf 0 ;;
        1|true) printf 1 ;;
        *) echo "Invalid HTTPS guard flag" >&2; return 2 ;;
    esac
}

web_read_guard() {
    local state="$conf/.https-guard.json"
    local format='^\{"anti_hijack":(true|false),"reject_default_handshake":(true|false),"custom_port_redirect":(true|false)\}$'
    anti=0 reject=0 redirect=0
    if [[ $action == https-guard-set ]]; then
        anti="$(web_guard_flag "${ARG_ANTI_HIJACK:?}")"
        reject="$(web_guard_flag "${ARG_REJECT_DEFAULT_HANDSHAKE:?}")"
        redirect="$(web_guard_flag "${ARG_CUSTOM_PORT_REDIRECT:?}")"
    elif [[ -e $state ]]; then
        [[ -f $state && ! -L $state && $(<"$state") =~ $format ]] || {
            echo 'Invalid HTTPS guard state' >&2
            return 1
        }
        if [[ ${BASH_REMATCH[1]} == true ]]; then anti=1; fi
        if [[ ${BASH_REMATCH[2]} == true ]]; then reject=1; fi
        if [[ ${BASH_REMATCH[3]} == true ]]; then redirect=1; fi
    fi
}

web_listeners() {
    local source="$1" host site
    web_http="$(compose_setting "$source" OPENRESTY_HTTP_PORT 80)"
    web_https="$(compose_setting "$source" OPENRESTY_HTTPS_PORT 443)"
    host="$(compose_setting "$source" OPENRESTY_BIND_HOST 0.0.0.0)"
    site="$(compose_setting "$source" OPENRESTY_SITE_DIR "$ARMILORE_ROOT/sites")"
    validate_sites_dir "$site" || { echo 'Invalid website directory' >&2; return 2; }
    compose_port 80 "$web_http" >/dev/null
    compose_port 443 "$web_https" >/dev/null
    [[ $web_http != "$web_https" ]] || { echo 'HTTP and HTTPS require distinct ports' >&2; return 2; }
    web_host="$(compose_bind_host "$host")"
}

web_listen() {
    local port="$1" flags="${2:-}"
    if [[ $web_host == 0.0.0.0 ]]; then
        printf '    listen %s%s;\n' "$port" "$flags"
        if grep -q . /proc/net/if_inet6 2>/dev/null; then
            printf '    listen [::]:%s%s;\n' "$port" "$flags"
        fi
    else
        printf '    listen %s:%s%s;\n' "$web_host" "$port" "$flags"
    fi
}

web_stage_http() {
    local previous="$conf/armilore-http.conf"
    if [[ -f $previous ]]; then
        grep -Fxq '# Managed by Armilore' "$previous" || {
            echo 'Existing armilore-http.conf is not managed by Armilore' >&2
            return 1
        }
        previous_generation="$(sed -nE 's|^ +location = /generation \{ return 200 "([A-Za-z0-9]+)"; \}$|\1|p' "$previous")"
    fi
    web_read_guard
    web_guard_json >"$web_stage/.https-guard.json"
    cat >"$web_stage/armilore-http.conf" <<EOF
# Managed by Armilore
map \$host \$armilore_custom_port_redirect { default $redirect; }
server {
    listen unix:/dev/shm/armilore-status.sock;
    server_name localhost;
    access_log off;
    location = /nginx_status { stub_status; }
    location = /generation { return 200 "$generation"; }
    location / { return 404; }
}
EOF
    # Reserve both configured ports without taking the default_server flag
    # away from a site. The explicit HTTPS guard owns it when enabled.
    {
        echo 'server {'
        web_listen "$web_http"
        echo '    server_name armilore.invalid;'
        echo '    return 404;'
        echo '}'
        if (( !anti && !reject )); then
            echo 'server {'
            web_listen "$web_https" ' ssl'
            echo '    server_name armilore.invalid;'
            echo '    ssl_reject_handshake on;'
            echo '    return 404;'
            echo '}'
        fi
    } >>"$web_stage/armilore-http.conf"
}

web_stage_guard() {
    local site=sites-enabled/00-default-https.conf marker='# Managed by Armilore HTTPS guard'
    if [[ -L $conf/$site ]] || { [[ -e $conf/$site ]] && { [[ ! -f $conf/$site ]] || ! grep -Fxq "$marker" "$conf/$site"; }; }; then
        if (( !anti && !reject )); then return 0; fi
        echo "Existing default site conflicts with HTTPS guard: $conf/$site" >&2
        return 1
    fi
    if (( anti || reject )); then
        local fallback="$conf/.https-guard"
        # A default TLS server that accepts handshakes needs its own certificate.
        # Never borrow a website's private key or expose its identity.
        if (( !reject )) && { [[ ! -s $fallback.key ]] ||
            ! openssl x509 -in "$fallback.crt" -noout -checkend 86400 >/dev/null 2>&1; }; then
            openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj '/CN=armilore.invalid' \
                -keyout "$web_stage/.https-guard.key" -out "$web_stage/.https-guard.crt" 2>/dev/null
            web_publish .https-guard.key
            web_publish .https-guard.crt
        fi
        {
            printf '%s\nserver {\n' "$marker"
            web_listen "$web_https" ' ssl default_server'
            echo '    server_name _;'
            if (( reject )); then
                echo '    ssl_reject_handshake on;'
            else
                printf '    ssl_certificate %s.crt;\n    ssl_certificate_key %s.key;\n' "$fallback" "$fallback"
            fi
            if (( anti )); then echo '    return 444;'; else echo '    return 404;'; fi
            echo '}'
        } >"$web_stage/00-default-https.conf"
    fi
    web_publish "$site"
}
