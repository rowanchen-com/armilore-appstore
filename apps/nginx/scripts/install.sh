#!/usr/bin/env bash
ensure_nginx_dirs() {
    mkdir -p \
        "${NGINX_DIR}/conf/sites-available" \
        "${NGINX_DIR}/conf/sites-enabled" \
        "${NGINX_DIR}/conf/custom.d" \
        "${NGINX_DIR}/conf/modsec" \
        "${NGINX_DIR}/logs" \
        "${NGINX_DIR}/run" \
        "${NGINX_DIR}/temp/client_body" \
        "${NGINX_DIR}/temp/proxy" \
        "${NGINX_DIR}/temp/fastcgi" \
        "${NGINX_DIR}/temp/uwsgi" \
        "${NGINX_DIR}/temp/scgi" \
        "${ARMILORE_SITES_DIR}" \
        "${ARMILORE_SERVER_DIR}/acme" \
        "${ARMILORE_TMP_DIR}"
    chown -R www-data:www-data "${NGINX_DIR}/temp" "${NGINX_DIR}/logs" 2>/dev/null || true
}

write_default_nginx_conf() {
    if [[ -f $NGINX_CONF ]]; then
        return 0
    fi
    cat > "$NGINX_CONF" <<EOF
# Managed by Armilore (${NGINX_DIR})
user www-data;
worker_processes auto;
worker_rlimit_nofile 1048576;
pid ${NGINX_DIR}/run/nginx.pid;
error_log ${NGINX_DIR}/logs/error.log warn;

events {
    use epoll;
    worker_connections 65535;
    multi_accept on;
}

http {
    include       ${NGINX_DIR}/conf/mime.types;
    default_type  application/octet-stream;

    sendfile           on;
    tcp_nopush         on;
    tcp_nodelay        on;
    keepalive_timeout  65;
    keepalive_requests 10000;
    types_hash_max_size 4096;
    server_names_hash_bucket_size 128;
    client_max_body_size 100m;
    server_tokens off;

    client_body_temp_path ${NGINX_DIR}/temp/client_body;
    proxy_temp_path       ${NGINX_DIR}/temp/proxy;
    fastcgi_temp_path     ${NGINX_DIR}/temp/fastcgi;
    uwsgi_temp_path       ${NGINX_DIR}/temp/uwsgi;
    scgi_temp_path        ${NGINX_DIR}/temp/scgi;

    log_format main '\$remote_addr - \$remote_user [\$time_local] "\$request" '
                    '\$status \$body_bytes_sent "\$http_referer" '
                    '"\$http_user_agent" "\$http_x_forwarded_for"';

    access_log ${NGINX_DIR}/logs/access.log main;

    # Compression (Gzip + Brotli + Zstd compiled into Armilore Nginx)
    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_min_length 1024;
    gzip_types text/plain text/css text/xml application/json application/javascript application/xml+rss image/svg+xml font/woff2;

    brotli on;
    brotli_comp_level 5;
    brotli_min_length 1024;
    brotli_types text/plain text/css text/xml application/json application/javascript application/xml+rss image/svg+xml font/woff2;

    zstd on;
    zstd_comp_level 4;
    zstd_min_length 1024;
    zstd_types text/plain text/css text/xml application/json application/javascript application/xml+rss image/svg+xml font/woff2;

    include ${NGINX_DIR}/conf/custom.d/*.conf;
    include ${NGINX_DIR}/conf/sites-enabled/*.conf;
}
EOF
}

write_systemd_unit() {
    cat > "$UNIT_FILE" <<EOF
[Unit]
Description=Armilore Enterprise Nginx Server
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=forking
PIDFile=${NGINX_DIR}/run/nginx.pid
ExecStartPre=${NGINX_BIN} -t -p ${NGINX_DIR} -c ${NGINX_CONF}
ExecStart=${NGINX_BIN} -p ${NGINX_DIR} -c ${NGINX_CONF}
ExecReload=${NGINX_BIN} -p ${NGINX_DIR} -c ${NGINX_CONF} -s reload
ExecStop=/bin/kill -s QUIT \$MAINPID
PrivateTmp=true
LimitNOFILE=1048576
Restart=on-failure
RestartSec=3s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

install_or_upgrade() (
    local mode="$1" arch bundle stage
    arch="$(armilore_arch)"
    if [[ $mode == install && -x $NGINX_BIN ]]; then echo 'Use upgrade for an installed server' >&2; exit 1; fi
    if [[ $mode == upgrade && ! -x $NGINX_BIN ]]; then echo 'Nginx has not been installed' >&2; exit 1; fi
    if [[ ! ${ARMILORE_APP_VERSION:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! -f versions/$ARMILORE_APP_VERSION/data.yml ]]; then
        echo 'Undeclared Nginx version' >&2
        exit 2
    fi
    mkdir -p "$ARMILORE_TMP_DIR"
    stage="$(mktemp -d "${ARMILORE_TMP_DIR}/nginx-stage-XXXXXX")"
    bundle="$stage/.bundle.tar.gz"
    trap 'rm -rf -- "${stage:?}"' EXIT

    echo '[progress] 15'
    validate_modules dav_ext,cache_purge,image_filter
    runtime_archive nginx "$ARMILORE_APP_VERSION" "$arch" "${ARMILORE_RELEASE_TAG:?}" "$bundle"

    echo '[progress] 55'
    tar --no-same-owner -xzf "$bundle" -C "$stage"
    [[ -x $stage/sbin/nginx && -s $stage/conf/mime.types && -s $stage/conf/fastcgi_params && -f $stage/VERSION ]] || { echo 'Incomplete Nginx bundle' >&2; exit 1; }
    local reported
    reported="$("$stage/sbin/nginx" -v 2>&1)"
    if [[ $(<"$stage/VERSION") != "$ARMILORE_APP_VERSION" || $reported != "nginx version: nginx/$ARMILORE_APP_VERSION" ]]; then
        echo 'Nginx bundle version mismatch' >&2
        exit 1
    fi
    armilore_ensure_web_user
    mkdir -p "$NGINX_DIR"
    deployment_begin "$NGINX_DIR" "$UNIT_NAME" conf "$mode"
    deployment_swap sbin lib modules VERSION

    # Seed standard Nginx base files (mime.types, fastcgi_params, etc.) without overwriting user configs
    mkdir -p "${NGINX_DIR}/conf"
    if [[ -d "$stage/conf" ]]; then
        for f in "$stage"/conf/*; do
            local base
            base="$(basename "$f")"
            [[ $base == nginx.conf ]] && continue
            [[ -e "${NGINX_DIR}/conf/${base}" ]] || cp -a "$f" "${NGINX_DIR}/conf/${base}"
        done
    fi

    ensure_nginx_dirs
    write_default_nginx_conf
    write_systemd_unit

    echo '[progress] 85'
    nginx_cmd -t
    deployment_start "$mode"
    "$NGINX_BIN" -V 2>&1
    deployment_commit "$ARMILORE_APP_VERSION"
)
