#!/usr/bin/env bash
source ../shared/scripts/deploy.sh
source ../shared/scripts/build.sh

NGINX_DIR="${ARMILORE_SERVER_DIR}/nginx"
NGINX_BIN="${NGINX_DIR}/sbin/nginx"
NGINX_CONF="${NGINX_DIR}/conf/nginx.conf"
UNIT_NAME="armilore-nginx.service"
UNIT_FILE="/etc/systemd/system/${UNIT_NAME}"
RELEASE_TAG="${ARMILORE_RELEASE_TAG:-${ARMILORE_DEFAULT_TAG:-}}"
if [[ -z $RELEASE_TAG && -n ${ARMILORE_APP_VERSION:-} ]]; then
    RELEASE_TAG="pkg-nginx-$ARMILORE_APP_VERSION"
fi

nginx_cmd() {
    "$NGINX_BIN" -p "$NGINX_DIR" -c "$NGINX_CONF" "$@"
}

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
    resolve_profile "$NGINX_DIR"
    runtime_archive nginx "$ARMILORE_APP_VERSION" "$arch" "$RELEASE_TAG" "$bundle"

    echo '[progress] 55'
    tar --no-same-owner -xzf "$bundle" -C "$stage"
    [[ -x $stage/sbin/nginx && -s $stage/conf/mime.types && -f $stage/VERSION ]] || { echo 'Incomplete Nginx bundle' >&2; exit 1; }
    local reported
    reported="$("$stage/sbin/nginx" -v 2>&1)"
    if [[ $(<"$stage/VERSION") != "$ARMILORE_APP_VERSION" || $reported != "nginx version: nginx/$ARMILORE_APP_VERSION" ]]; then
        echo 'Nginx bundle version mismatch' >&2
        exit 1
    fi
    armilore_ensure_web_user
    mkdir -p "$NGINX_DIR"
    deployment_begin "$NGINX_DIR" "$UNIT_NAME" conf
    printf '%s\n' "$ARG_PROFILE" > "$stage/PROFILE"
    deployment_swap sbin lib modules VERSION PROFILE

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
    deployment_commit
)

case "$1" in
    detect)
        if [[ ! -x $NGINX_BIN ]]; then
            echo absent
            exit 0
        fi
        ver="$("$NGINX_BIN" -v 2>&1 | sed -n 's/.*nginx\/\([0-9A-Za-z._-]*\).*/\1/p' | head -1)"
        [[ -z $ver && -f "${NGINX_DIR}/VERSION" ]] && ver="$(cat "${NGINX_DIR}/VERSION")"
        status="stopped"
        if systemctl is-active --quiet "$UNIT_NAME"; then status="running"; fi
        if [[ ${CHECK_UPDATES:-0} == 1 ]]; then
            remote_ver="$(curl --proto '=https' --proto-redir '=https' -fsSL --max-time 5 "$(armilore_download_url "$RELEASE_TAG" "VERSION")" 2>/dev/null | tr -d '\r\n' || true)"
            if [[ -z $remote_ver ]]; then
                printf '%s\t%s\t\tunknown\n' "$status" "$ver"
                exit 0
            fi
            if newer_version "$ver" "$remote_ver"; then
                printf '%s\t%s\t%s\n' "$status" "$ver" "$remote_ver"
                exit 0
            fi
        fi
        printf '%s\t%s\n' "$status" "$ver"
        ;;
    install)
        install_or_upgrade install ;;
    upgrade)
        install_or_upgrade upgrade ;;
    test)
        auth_dir="$ARMILORE_SERVER_DIR/htpasswd"
        if [[ -d $auth_dir ]]; then
            chgrp www-data "$auth_dir"
            chmod 0710 "$auth_dir"
            find "$auth_dir" -maxdepth 1 -type f -name '*.htpasswd' -exec chgrp www-data {} +
        fi
        nginx_cmd -t ;;
    reload)
        nginx_cmd -t
        systemctl reload "$UNIT_NAME" ;;
    start|stop|restart)
        systemctl "$1" "$UNIT_NAME" ;;
    sites)
        ls -la "${NGINX_DIR}/conf/sites-enabled" "${NGINX_DIR}/conf/custom.d" 2>/dev/null || true ;;
    modules)
        "$NGINX_BIN" -V 2>&1 ;;
    logs)
        journalctl -u "$UNIT_NAME" --no-pager -n 100
        if [[ -f "${NGINX_DIR}/logs/error.log" ]]; then
            printf '\n--- %s/logs/error.log ---\n' "$NGINX_DIR"
            tail -n 100 "${NGINX_DIR}/logs/error.log"
        fi ;;
    uninstall)
        systemctl disable --now "$UNIT_NAME" 2>/dev/null || true
        rm -f "$UNIT_FILE"
        systemctl daemon-reload
        rm -rf "${NGINX_DIR}/sbin" "${NGINX_DIR}/lib" "${NGINX_DIR}/modules" "${NGINX_DIR}/temp" "${NGINX_DIR}/run"
        echo "Armilore Nginx uninstalled (site configs and logs preserved under ${NGINX_DIR}/conf and ${NGINX_DIR}/logs)." ;;
    *)
        exit 2 ;;
esac
