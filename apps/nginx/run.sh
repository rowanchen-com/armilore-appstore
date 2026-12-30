#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/deploy.sh
source ../shared/scripts/build.sh

NGINX_DIR="${ARMILORE_SERVER_DIR}/nginx"
NGINX_BIN="${NGINX_DIR}/sbin/nginx"
NGINX_CONF="${NGINX_DIR}/conf/nginx.conf"
UNIT_NAME="armilore-nginx.service"
UNIT_FILE="/etc/systemd/system/${UNIT_NAME}"

nginx_cmd() {
    "$NGINX_BIN" -p "$NGINX_DIR" -c "$NGINX_CONF" "$@"
}

source ./scripts/install.sh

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
        printf '%s\t%s\n' "$status" "$ver"
        ;;
    install)
        install_or_upgrade install ;;
    upgrade)
        install_or_upgrade upgrade ;;
    test)
        nginx_cmd -t ;;
    reload)
        if [[ ${ARMILORE_WORKBENCH:-} == 1 ]]; then
            # The configuration transaction already checked this exact file.
            nginx_cmd -s reload
        else
            nginx_cmd -t
            systemctl reload "$UNIT_NAME"
        fi ;;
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
        deployment_remove_unit "$UNIT_NAME"
        rm -rf "${NGINX_DIR}/sbin" "${NGINX_DIR}/lib" "${NGINX_DIR}/modules" "${NGINX_DIR}/temp" "${NGINX_DIR}/run"
        echo "Armilore Nginx uninstalled (site configs and logs preserved under ${NGINX_DIR}/conf and ${NGINX_DIR}/logs)." ;;
    *)
        exit 2 ;;
esac
