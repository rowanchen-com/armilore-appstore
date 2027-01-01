#!/usr/bin/env bash
source ../shared/scripts/deploy.sh
source ../shared/scripts/build.sh

MYSQL_DIR="${ARMILORE_SERVER_DIR}/$product"
MYSQL_BIN="${MYSQL_DIR}/bin/mysqld"
if [[ $product == mariadb ]]; then MYSQL_BIN="$MYSQL_DIR/bin/mariadbd"; fi
MYSQL_CLI="${MYSQL_DIR}/bin/mysql"
MYSQL_DUMP="${MYSQL_DIR}/bin/mysqldump"
MYSQL_CONF="${MYSQL_DIR}/conf/my.cnf"
MYSQL_CLIENT_CNF="${MYSQL_DIR}/.my.cnf"
MYSQL_SOCK="${MYSQL_DIR}/run/mysqld.sock"
UNIT_NAME="armilore-$product.service"
UNIT_FILE="/etc/systemd/system/${UNIT_NAME}"

ensure_mysql_user() {
    if ! getent group mysql >/dev/null 2>&1; then
        groupadd --system mysql
    fi
    if ! id -u mysql >/dev/null 2>&1; then
        useradd --system --gid mysql --no-create-home --shell /usr/sbin/nologin mysql 2>/dev/null || \
            useradd --system --gid mysql --no-create-home --shell /sbin/nologin mysql
    fi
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
innodb_buffer_pool_size = ${ARG_INNODB_BUFFER_POOL_SIZE:-256M}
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
Description=Armilore Standalone $product Server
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
TimeoutStopSec=300
PrivateTmp=true
NoNewPrivileges=true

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
    umask 022
}

mysql_client_args() {
    if [[ -f $MYSQL_CLIENT_CNF ]]; then
        connection=(--defaults-file="$MYSQL_CLIENT_CNF")
    else
        connection=(--socket="$MYSQL_SOCK" -u root)
    fi
}

mysql_client_exec() {
    local -a connection
    mysql_client_args
    "$MYSQL_CLI" "${connection[@]}" "$@"
}

mysql_database_flags() {
    dump_flags=(--single-transaction --quick --hex-blob --no-tablespaces --default-character-set=utf8mb4)
    if [[ $product != mariadb ]]; then dump_flags+=(--set-gtid-purged=OFF); fi
}

mysql_dump_exec() {
    if [[ -f $MYSQL_CLIENT_CNF ]]; then
        "$MYSQL_DUMP" --defaults-file="$MYSQL_CLIENT_CNF" "$@"
    else
        "$MYSQL_DUMP" --socket="$MYSQL_SOCK" -u root "$@"
    fi
}

# The host provides the loader and glibc; the archive carries other linked libraries.
sql_prebuilt_host() {
    local libc
    libc="$(getconf GNU_LIBC_VERSION 2>/dev/null)" || return 1
    [[ $libc =~ ^glibc[[:space:]]+([0-9]+\.[0-9]+(\.[0-9]+)*)$ ]] || return 1
    printf '%s\n' 2.34 "${BASH_REMATCH[1]}" | sort -V -C
}

sql_archive() {
    local method="${ARG_BUILD:-auto}" tag="${ARMILORE_RELEASE_TAG:?}" status sums
    local name="$product-$ver-linux-$arch.tar.gz"
    if [[ $method == auto ]]; then
        method=source
        if sql_prebuilt_host; then
            sums="$(armilore_download_url "$tag" SHA256SUMS.txt)"
            if ! status="$(curl -q --proto '=https' --proto-redir '=https' -sSLI --retry 2 \
                --connect-timeout 15 --max-time 50 -o /dev/null -w '%{http_code}' "$sums")"; then
                echo "Cannot download $tag/SHA256SUMS.txt" >&2
                return 1
            fi
            case "$status" in
                200) method=prebuilt ;;
                404) echo "No published $tag yet. Compiling from pinned source." ;;
                *) echo "Package lookup failed (HTTP $status)" >&2; return 1 ;;
            esac
        else
            echo "No published package for this libc yet. Compiling from pinned source."
        fi
    fi
    case "$method" in
        source) host_compile "$product" "$ver" "$bundle" "$arch" ;;
        prebuilt)
            sql_prebuilt_host || {
                echo "Prebuilt packages require glibc 2.34 or newer." >&2; return 2; }
            armilore_fetch_verified "$tag" "$name" "$bundle" || return 1
            # Older releases share the tag but lack bundled libraries. Only
            # fall back after a verified download, never on network/hash errors.
            if [[ $(tar -xOzf "$bundle" --occurrence=1 lib/.armilore-glibc 2>/dev/null) != GLIBC_2.34 ]]; then
                if [[ ${ARG_BUILD:-auto} != auto ]]; then
                    echo "No compatible prebuilt package for $tag. Select a source build." >&2
                    return 2
                fi
                echo "No published portable $tag yet. Compiling from pinned source."
                host_compile "$product" "$ver" "$bundle" "$arch"
            fi ;;
        *) return 2 ;;
    esac
}

sql_ready() {
    for _ in {1..120}; do
        if [[ -S $MYSQL_SOCK ]] && mysql_client_exec -BN -e 'SELECT 1' >/dev/null 2>&1; then return 0; fi
        sleep 1
    done
    echo "Socket authentication failed. Inspect $MYSQL_DIR/logs/error.log" >&2
    return 1
}

install_or_upgrade_mysql() (
    local mode="$1" ver="${ARMILORE_APP_VERSION:?}" bind="${ARG_BIND:-127.0.0.1}" port="${ARG_PORT:-3306}"
    local root_pw="" existing=0 old stage arch bundle path
    for path in "$MYSQL_DIR" "$MYSQL_DIR"/{conf,run,data,logs} "$MYSQL_CLIENT_CNF" "$UNIT_FILE"; do
        [[ ! -L $path ]] || { echo "Refusing managed symlink: $path" >&2; exit 2; }
    done
    [[ $ver =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -f versions/$ver/data.yml ]] || exit 2
    if [[ $mode == install ]]; then
        IFS= read -r root_pw || true
        [[ ! -e $MYSQL_BIN && ! -e $UNIT_FILE && ! -e $MYSQL_DIR/VERSION ]] || exit 2
        if [[ -s $MYSQL_DIR/RETAINED ]]; then
            [[ $(<"$MYSQL_DIR/RETAINED") == "$ver" ]] || { echo 'Reinstall the retained version first' >&2; exit 2; }
            existing=1
        else
            [[ $root_pw =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ && $bind =~ ^(127\.0\.0\.1|0\.0\.0\.0)$ ]] || exit 2
            [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || exit 2
            [[ ${ARG_INNODB_BUFFER_POOL_SIZE:-256M} =~ ^(128M|256M|512M|1G|2G|4G)$ ]] || exit 2
            if [[ -e $MYSQL_CLIENT_CNF || -e $MYSQL_CONF || ( -d $MYSQL_DIR/data && -n $(ls -A "$MYSQL_DIR/data") ) ]]; then
                echo "Untracked SQL files found. Preserve and recover them before installing." >&2
                exit 1
            fi
        fi
    else
        [[ -x $MYSQL_BIN && -s $MYSQL_DIR/VERSION ]] || exit 2
        old="$(<"$MYSQL_DIR/VERSION")"
        [[ ${old%.*} == "${ver%.*}" && $(printf '%s\n' "$old" "$ver" | sort -V | head -1) == "$old" ]] || {
            echo "Use logical backup and migration to change SQL series." >&2; exit 2; }
        existing=1
    fi
    if (( existing )); then [[ -s $MYSQL_CLIENT_CNF && -s $MYSQL_CONF && -d $MYSQL_DIR/data/mysql ]]; fi
    if (( !existing )) && command -v ss >/dev/null && [[ -n $(ss -H -ltn "sport = :$port") ]]; then
        echo "TCP port $port is already in use. Choose another port." >&2
        exit 2
    fi
    arch="$(armilore_arch)"
    mkdir -p "$ARMILORE_TMP_DIR"
    stage="$(mktemp -d "$ARMILORE_TMP_DIR/$product-stage-XXXXXXXX")"
    bundle="$stage/archive"
    trap 'rm -rf -- "${stage:?}"' EXIT
    echo '[progress] 10'
    sql_archive
    tar --no-same-owner -xzf "$bundle" -C "$stage"
    [[ $(<"$stage/VERSION") == "$ver" && -d $stage/lib && -d $stage/share ]]
    if [[ $product == mariadb ]]; then [[ -x $stage/scripts/mariadb-install-db ]]; fi
    for cmd in "${MYSQL_BIN##*/}" mysql mysqldump; do
        "$stage/bin/$cmd" --no-defaults --version
    done
    "$stage/bin/${MYSQL_BIN##*/}" --no-defaults --version | grep -F "$ver"
    echo '[progress] 55'
    ensure_mysql_user
    [[ $(id -u mysql) != 0 ]]
    mkdir -p "$MYSQL_DIR/conf"
    install -d -o mysql -g mysql -m 0700 "$MYSQL_DIR"/{data,logs,run}
    deployment_begin "$MYSQL_DIR" "$UNIT_NAME" conf
    if (( existing )); then
        deployment_checkpoint
        if [[ $mode == install ]]; then deployment_keep_stopped=0; fi
    else
        deployment_fresh=1
        deployment_auth="$MYSQL_CLIENT_CNF"
    fi
    deployment_swap bin lib share scripts VERSION
    write_my_cnf "$bind" "$port"
    write_mysql_unit
    if (( !existing )); then
        echo '[progress] 75'
        if [[ $product == mariadb ]]; then
            "$MYSQL_DIR/scripts/mariadb-install-db" --defaults-file="$MYSQL_CONF" --basedir="$MYSQL_DIR" \
                --datadir="$MYSQL_DIR/data" --user=mysql --auth-root-authentication-method=normal --skip-test-db
        else
            "$MYSQL_BIN" --defaults-file="$MYSQL_CONF" --initialize-insecure --user=mysql
        fi
        write_client_auth "$root_pw"
        # Set the root secret inside server startup, before accepting connections.
        (umask 077; printf "ALTER USER 'root'@'localhost' IDENTIFIED BY '%s';\n" "$root_pw" > "$MYSQL_DIR/conf/init.sql")
        chgrp mysql "$MYSQL_DIR/conf/init.sql"
        chmod 0640 "$MYSQL_DIR/conf/init.sql"
        printf '\n[mysqld]\ninit-file = %s/conf/init.sql\n' "$MYSQL_DIR" >> "$MYSQL_CONF"
    fi
    deployment_start "$mode"
    if (( !deployment_keep_stopped )); then sql_ready; fi
    if (( !existing )); then
        sed -i '/^init-file = /d' "$MYSQL_CONF"
        rm -f -- "$MYSQL_DIR/conf/init.sql"
    fi
    deployment_commit "$ver"
    rm -f -- "$MYSQL_DIR/RETAINED"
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
    start|restart) systemctl "$1" "$UNIT_NAME"; sql_ready ;;
    stop) systemctl stop "$UNIT_NAME" ;;
    logs)
        if [[ -f "${MYSQL_DIR}/logs/error.log" ]]; then
            tail -n 200 "${MYSQL_DIR}/logs/error.log"
        else
            journalctl -u "$UNIT_NAME" --no-pager -n 200
        fi
        ;;
    uninstall)
        [[ -s $MYSQL_DIR/VERSION && -x $MYSQL_BIN ]]
        systemctl disable --now "$UNIT_NAME"
        if systemctl is-active --quiet "$UNIT_NAME"; then exit 1; fi
        mv "$MYSQL_DIR/VERSION" "$MYSQL_DIR/RETAINED"
        rm -f "$UNIT_FILE"
        systemctl daemon-reload
        for name in mysql mysqldump; do
            if [[ -L /usr/local/bin/$name && $(readlink "/usr/local/bin/$name") == "$MYSQL_DIR/bin/$name" ]]; then
                rm -- "/usr/local/bin/$name"
            fi
        done
        rm -rf "${MYSQL_DIR}/bin" "${MYSQL_DIR}/lib" "${MYSQL_DIR}/share" "${MYSQL_DIR}/scripts"
        echo "Standalone $product binaries removed. Data directory preserved at ${MYSQL_DIR}/data."
        ;;
    inventory_slow_log)
        # Read the recipe's own regular log only. Emit numeric fields, never SQL or client text.
        file="$MYSQL_DIR/logs/slow.log"
        [[ $(mysql_client_exec -BN -e 'SELECT @@GLOBAL.slow_query_log_file') == "$file" ]] || {
            echo "Slow log path differs from the managed log" >&2
            exit 2
        }
        [[ ! -L $MYSQL_DIR && ! -L $MYSQL_DIR/logs && ! -L $file ]] || exit 2
        [[ -e $file ]] || exit 0
        [[ -f $file ]] || exit 2
        LC_ALL=C tail -c 2097152 -- "$file" | LC_ALL=C awk '
            function emit(ts) {
                if (!pending) return
                printf "{\"started\":%s,\"duration_ms\":%.3f,\"lock_ms\":%.3f,\"sent\":%.0f,\"examined\":%.0f}\n", ts, duration*1000, lock*1000, sent, examined
                pending=0
            }
            /^# Query_time: / {
                emit("null")
                if ($3 !~ /^[0-9]+([.][0-9]+)?$/ || $4 != "Lock_time:" || $5 !~ /^[0-9]+([.][0-9]+)?$/) next
                if ($6 != "Rows_sent:" || $7 !~ /^[0-9]+$/ || $8 != "Rows_examined:" || $9 !~ /^[0-9]+$/) next
                duration=$3; lock=$5; sent=$7; examined=$9; pending=1
            }
            /^SET timestamp=[0-9]+([.][0-9]+)?;$/ && pending { emit(sprintf("%.0f",int(substr($0,15)+0))) }
            END { emit("null") }
        ' | tail -n 50
        ;;
    inventory_export)
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ ]] || exit 2
        case "$ARG_DATABASE" in mysql|information_schema|performance_schema|sys) exit 2;; esac
        mysql_client_args
        mysql_database_flags
        dump_flags+=(--skip-triggers --skip-add-drop-table --skip-add-locks)
        exec "$MYSQL_DUMP" "${connection[@]}" "${dump_flags[@]}" "$ARG_DATABASE"
        ;;
    inventory_import)
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ && $ARG_FORMAT == sql ]] || exit 2
        case "$ARG_DATABASE" in mysql|information_schema|performance_schema|sys) exit 2;; esac
        mysql_client_args
        exec "$MYSQL_CLI" "${connection[@]}" --batch --binary-mode --local-infile=0 --skip-reconnect \
            --max-allowed-packet=1G --default-character-set=utf8mb4 --database="$ARG_DATABASE"
        ;;
    inventory_diagnostics)
        # The panel supplies fixed inventory queries via stdin.
        mysql_client_args
        exec "$MYSQL_CLI" "${connection[@]}" --batch --skip-column-names --binary-mode --default-character-set=utf8mb4 --skip-reconnect
        ;;
    inventory|inventory_accounts|tables|revoke|grant|list|users|create|provision|user|password|drop-user|backup|dump|drop|restore)
        sql_service "$1" "$product" mysql_client_exec mysql_dump_exec
        ;;
    *) exit 2 ;;
esac
