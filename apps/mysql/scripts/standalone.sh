#!/usr/bin/env bash
source ../shared/scripts/deploy.sh

MYSQL_DIR="${ARMILORE_SERVER_DIR}/mysql"
MYSQL_BIN="${MYSQL_DIR}/bin/mysqld"
MYSQL_CLI="${MYSQL_DIR}/bin/mysql"
MYSQL_DUMP="${MYSQL_DIR}/bin/mysqldump"
MYSQL_CONF="${MYSQL_DIR}/conf/my.cnf"
MYSQL_CLIENT_CNF="${MYSQL_DIR}/.my.cnf"
MYSQL_SOCK="${MYSQL_DIR}/run/mysqld.sock"
UNIT_NAME="armilore-mysql.service"
UNIT_FILE="/etc/systemd/system/${UNIT_NAME}"

mysql_arch() {
    case "$(uname -m)" in
        x86_64|amd64)  echo "x86_64" ;;
        aarch64|arm64) echo "aarch64" ;;
        *) echo "Unsupported CPU architecture: $(uname -m)" >&2; exit 1 ;;
    esac
}

ensure_mysql_user() {
    if ! getent group mysql >/dev/null 2>&1; then
        groupadd --system mysql
    fi
    if ! id -u mysql >/dev/null 2>&1; then
        useradd --system --gid mysql --no-create-home --shell /usr/sbin/nologin mysql 2>/dev/null || \
            useradd --system --gid mysql --no-create-home --shell /sbin/nologin mysql
    fi
}

ensure_mysql_deps() {
    case "$(armilore_pkg_family)" in
        apt)
            local pkgs=(xz-utils libnuma1)
            if apt-cache show libaio1t64 >/dev/null 2>&1; then
                pkgs+=(libaio1t64)
            else
                pkgs+=(libaio1)
            fi
            if apt-cache show libncurses6 >/dev/null 2>&1; then
                pkgs+=(libncurses6)
            fi
            apt-get update -qq
            DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends "${pkgs[@]}"
            ;;
        dnf)
            dnf install -y -q xz libaio numactl-libs ncurses-libs
            ;;
        *)
            echo "Unsupported Linux distribution for standalone MySQL" >&2
            exit 1
            ;;
    esac
}

write_my_cnf() {
    local bind="${1:-127.0.0.1}" port="${2:-3306}"
    if [[ -f $MYSQL_CONF ]]; then
        return 0
    fi
    cat > "$MYSQL_CONF" <<EOF
# Managed by Armilore
[mysqld]
user = mysql
basedir = ${MYSQL_DIR}
datadir = ${MYSQL_DIR}/data
socket = ${MYSQL_SOCK}
pid-file = ${MYSQL_DIR}/run/mysqld.pid
bind-address = ${bind}
port = ${port}
character-set-server = utf8mb4
collation-server = utf8mb4_unicode_ci
default_storage_engine = InnoDB
max_connections = 200
max_connect_errors = 100
table_open_cache = 2000
max_allowed_packet = 64M
open_files_limit = 65535
key_buffer_size = 32M
sort_buffer_size = 2M
read_buffer_size = 2M
read_rnd_buffer_size = 4M
join_buffer_size = 2M
thread_cache_size = 16
thread_stack = 256K
tmp_table_size = 64M
max_heap_table_size = 64M
myisam_sort_buffer_size = 32M
innodb_buffer_pool_size = 256M
innodb_log_buffer_size = 16M
innodb_flush_log_at_trx_commit = 1
innodb_lock_wait_timeout = 50
innodb_max_dirty_pages_pct = 75
innodb_read_io_threads = 4
innodb_write_io_threads = 4
log-error = ${MYSQL_DIR}/logs/error.log
slow_query_log = 1
slow_query_log_file = ${MYSQL_DIR}/logs/slow.log
long_query_time = 2

[client]
socket = ${MYSQL_SOCK}
default-character-set = utf8mb4
EOF
    chmod 0644 "$MYSQL_CONF"
}

write_mysql_unit() {
    cat > "$UNIT_FILE" <<EOF
[Unit]
Description=Armilore Standalone MySQL Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=mysql
Group=mysql
ExecStart=${MYSQL_BIN} --defaults-file=${MYSQL_CONF}
LimitNOFILE=65535
Restart=on-failure
RestartSec=3s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

write_client_auth() {
    local pw="$1"
    umask 077
    cat > "$MYSQL_CLIENT_CNF" <<EOF
[client]
user=root
password=${pw}
socket=${MYSQL_SOCK}
EOF
    chmod 0600 "$MYSQL_CLIENT_CNF"
}

mysql_client_exec() {
    if [[ -f $MYSQL_CLIENT_CNF ]]; then
        "$MYSQL_CLI" --defaults-extra-file="$MYSQL_CLIENT_CNF" "$@"
    else
        "$MYSQL_CLI" --socket="$MYSQL_SOCK" -u root "$@"
    fi
}

mysql_dump_exec() {
    if [[ -f $MYSQL_CLIENT_CNF ]]; then
        "$MYSQL_DUMP" --defaults-extra-file="$MYSQL_CLIENT_CNF" "$@"
    else
        "$MYSQL_DUMP" --socket="$MYSQL_SOCK" -u root "$@"
    fi
}

install_or_upgrade_mysql() (
    local mode="$1" ver="${ARMILORE_APP_VERSION:-8.4.13}" bind="${ARG_BIND:-127.0.0.1}" port="${ARG_PORT:-3306}"
    local root_pw=""
    if [[ $mode == install ]]; then
        IFS= read -r root_pw || true
        [[ $root_pw =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || { echo "Root password must be 12-100 valid characters" >&2; exit 2; }
        if [[ -x $MYSQL_BIN ]]; then echo "Standalone MySQL is already installed; use upgrade instead." >&2; exit 1; fi
    else
        [[ -x $MYSQL_BIN ]] || { echo "Standalone MySQL is not installed" >&2; exit 1; }
    fi

    [[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid MySQL version: $ver" >&2; exit 2; }
    local series="${ver%.*}"
    local march
    march="$(mysql_arch)"
    local url
    url="$(armilore_raw_url "https://cdn.mysql.com/Downloads/MySQL-${series}/mysql-${ver}-linux-glibc2.28-${march}.tar.xz")"

    ensure_mysql_user
    ensure_mysql_deps
    mkdir -p "$ARMILORE_TMP_DIR" "$MYSQL_DIR"/{conf,data,logs,run}
    chown -R mysql:mysql "$MYSQL_DIR"/{data,logs,run}

    local bundle="${ARMILORE_TMP_DIR}/mysql-${ver}-${march}.tar.xz"
    local stage
    stage="$(mktemp -d "${ARMILORE_TMP_DIR}/mysql-stage-XXXXXX")"
    trap 'rm -rf -- "${stage:-}" "${bundle:-}"' EXIT

    echo '[progress] 15'
    echo "Downloading official MySQL ${ver} (${march}) from ${url}"
    curl --proto '=https' --proto-redir '=https' -fSL --retry 3 --connect-timeout 20 "$url" -o "$bundle"

    echo '[progress] 55'
    tar -xJf "$bundle" -C "$stage" --strip-components=1
    test -x "$stage/bin/mysqld" && test -x "$stage/bin/mysql" || { echo "Invalid MySQL archive" >&2; exit 1; }
    printf '%s\n' "$ver" > "$stage/VERSION"

    deployment_begin "$MYSQL_DIR" "$UNIT_NAME" conf
    deployment_swap bin lib share VERSION

    write_my_cnf "$bind" "$port"
    write_mysql_unit

    if [[ $mode == install && ! -d "${MYSQL_DIR}/data/mysql" ]]; then
        echo '[progress] 75'
        "$MYSQL_BIN" --defaults-file="$MYSQL_CONF" --initialize-insecure --user=mysql
    fi
    chown -R mysql:mysql "$MYSQL_DIR"/{data,logs,run}

    echo '[progress] 85'
    deployment_start "$mode"
    for _ in $(seq 1 60); do
        if [[ -S $MYSQL_SOCK ]]; then break; fi
        sleep 0.5
    done
    test -S "$MYSQL_SOCK" || { echo "MySQL socket did not appear at ${MYSQL_SOCK}" >&2; exit 1; }

    if [[ $mode == install ]]; then
        local esc_pw="${root_pw//\'/\'\'}"
        "$MYSQL_CLI" --socket="$MYSQL_SOCK" -u root -e "ALTER USER 'root'@'localhost' IDENTIFIED BY '${esc_pw}'; FLUSH PRIVILEGES;"
        write_client_auth "$root_pw"
    fi

    [[ -e /usr/local/bin/mysql ]] || ln -sf "$MYSQL_CLI" /usr/local/bin/mysql
    [[ -e /usr/local/bin/mysqldump ]] || ln -sf "$MYSQL_DUMP" /usr/local/bin/mysqldump

    "$MYSQL_BIN" --version
    deployment_commit "$ver"
)

case "$1" in
    detect)
        if [[ ! -x $MYSQL_BIN ]]; then
            echo absent
            exit 0
        fi
        ver="$(cat "${MYSQL_DIR}/VERSION" 2>/dev/null || "$MYSQL_BIN" --version | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+\.[0-9]+/){sub(/[^0-9.].*/,"",$i); print $i; exit}}')"
        status=stopped
        if systemctl is-active --quiet "$UNIT_NAME"; then status=running; fi
        printf '%s\t%s\n' "$status" "${ver:-unknown}"
        ;;
    install) install_or_upgrade_mysql install ;;
    upgrade) install_or_upgrade_mysql upgrade ;;
    start|stop|restart) systemctl "$1" "$UNIT_NAME" ;;
    logs)
        if [[ -f "${MYSQL_DIR}/logs/error.log" ]]; then
            tail -n 200 "${MYSQL_DIR}/logs/error.log"
        else
            journalctl -u "$UNIT_NAME" --no-pager -n 200
        fi
        ;;
    uninstall)
        systemctl disable --now "$UNIT_NAME" 2>/dev/null || true
        rm -f "$UNIT_FILE"
        systemctl daemon-reload
        rm -rf "${MYSQL_DIR}/bin" "${MYSQL_DIR}/lib" "${MYSQL_DIR}/share" "${MYSQL_DIR}/VERSION"
        echo "Standalone MySQL binaries removed. Data directory preserved at ${MYSQL_DIR}/data."
        ;;
    inventory|inventory_accounts|tables|revoke|grant|list|users|create|user|password|backup|dump|drop|restore)
        sql_service "$1" mysql mysql "$UNIT_NAME" mysql_client_exec mysql_dump_exec
        ;;
    *) exit 2 ;;
esac
