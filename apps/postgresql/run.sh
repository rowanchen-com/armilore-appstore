#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
pg() { runuser -u postgres -- psql -X -v ON_ERROR_STOP=1 "$@"; }

validate_names() {
    if [[ -v ARG_DATABASE ]]; then
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ && $ARG_DATABASE != postgres && $ARG_DATABASE != template[01] ]] || exit 2
    fi
    if [[ -v ARG_USER ]]; then
        [[ $ARG_USER =~ ^[a-z][a-z0-9_]{0,30}$ && $ARG_USER != postgres && $ARG_USER != pg_* ]] || exit 2
    fi
}

backup() {
    prepare_backup
    trap 'rm -f -- "$dest.part"' EXIT
    if [[ $1 == backup ]]; then
        dest="$backup_dir/postgresql-all-$stamp.sql"
        runuser -u postgres -- pg_dumpall > "$dest.part"
    else
        dest="$backup_dir/postgresql-db-$ARG_DATABASE-$stamp.dump"
        runuser -u postgres -- pg_dump -Fc "$ARG_DATABASE" > "$dest.part"
        runuser -u postgres -- pg_restore -l < "$dest.part" >/dev/null
    fi
    test -s "$dest.part"
    mv "$dest.part" "$dest"
    echo "$dest"
}

# Logical side-by-side migration. No database is ever dropped, even on failure.
migrate_database() (
    set -euo pipefail
    local mode="$1" source="${ARG_DATABASE:?}" target="${ARG_DESTINATION:?}" port="${ARG_PORT:?}"
    local socket=/var/run/postgresql from src_major dst_major bin bytes avail dir tables target_tables space
    [[ $target =~ ^[a-z][a-z0-9_]{0,47}$ && $target != postgres && $target != template[01] ]] || exit 2
    [[ $port =~ ^[1-9][0-9]{3,4}$ ]] && (( port >= 1024 && port <= 65535 )) || exit 2
    from="$(pg -At -d "$source" -c 'SHOW port')"
    [[ $from =~ ^[0-9]+$ && $port != "$from" ]] || exit 2
    src() { pg -h "$socket" -p "$from" -At -d "$source" "$@"; }
    dst() { pg -h "$socket" -p "$port" -At -d postgres "$@"; }
    src_major="$(src -c "SELECT current_setting('server_version_num')::int / 10000")"
    dst_major="$(dst -c "SELECT current_setting('server_version_num')::int / 10000")"
    [[ $src_major =~ ^[0-9]+$ && $dst_major =~ ^[0-9]+$ ]] && (( dst_major > src_major )) || { echo 'The destination must run a newer major release' >&2; exit 2; }
    [[ $(dst -c "SELECT count(*) FROM pg_database WHERE datname='$target'") == 0 ]] || { echo 'Destination already exists' >&2; exit 1; }
    [[ $(dst -c 'SELECT pg_is_in_recovery()') == f ]] || exit 1
    bin="/usr/lib/postgresql/$dst_major/bin"
    for tool in pg_dump pg_restore createdb; do test -x "$bin/$tool"; done
    dir="$(dst -c 'SHOW data_directory')"
    bytes="$(src -c 'SELECT pg_database_size(current_database())')"
    [[ $bytes =~ ^[0-9]+$ && $dir == /* ]] || exit 2
    prepare_backup
    for space in "$dir" "$backup_dir"; do
        avail="$(df -B1 --output=avail -- "$space" | tail -n 1 | tr -d ' ')"
        [[ $avail =~ ^[0-9]+$ ]] && (( avail > bytes * 2 + 268435456 )) || { echo "Insufficient free space in $space" >&2; exit 1; }
    done
    tables="$(src -c 'SELECT count(*) FROM pg_stat_user_tables')"
    echo "PostgreSQL $src_major ($from/$source) -> $dst_major ($port/$target), $bytes bytes, $tables tables"
    src -c 'SELECT extname,extversion FROM pg_extension ORDER BY 1'
    if [[ $mode == migrate-check ]]; then exit 0; fi
    local dest="$backup_dir/postgresql-db-$source-$stamp.dump"
    trap 'rm -f -- "$dest.part"' EXIT
    runuser -u postgres -- "$bin/pg_dump" -h "$socket" -p "$from" -w -Fc -d "$source" > "$dest.part"
    test -s "$dest.part"
    runuser -u postgres -- "$bin/pg_restore" -l < "$dest.part" >/dev/null
    ln -- "$dest.part" "$dest"
    sha256sum -- "$dest"
    runuser -u postgres -- "$bin/createdb" -h "$socket" -p "$port" -w -T template0 "$target"
    if ! runuser -u postgres -- "$bin/pg_restore" -h "$socket" -p "$port" -w --exit-on-error -1 -d "$target" < "$dest"; then
        echo "Restore failed. The source and dump remain intact. Inspect $port/$target before retrying." >&2
        exit 1
    fi
    target_tables="$(pg -h "$socket" -p "$port" -At -d "$target" -c 'SELECT count(*) FROM pg_stat_user_tables')"
    [[ $tables == "$target_tables" ]] || { echo "Table counts differ. Do not cut over." >&2; exit 1; }
    echo "Copied $tables tables. Verify application data and access before switching connections."
)

validate_names
case "$1" in
    migrate-check|migrate-copy) migrate_database "$1" ;;
    inventory)
        pg -At -F $'\t' -c "SELECT datname,pg_get_userbyid(datdba),pg_encoding_to_char(encoding),pg_size_pretty(pg_database_size(datname)) FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres' ORDER BY 1" ;;
    inventory_accounts)
        pg -At -F $'\t' -c "SELECT r.rolname, COALESCE((SELECT string_agg(datname, ', ' ORDER BY datname) FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres' AND has_database_privilege(r.oid,oid,'CONNECT')), '-'), COALESCE(r.rolvaliduntil::text,'—') FROM pg_roles r WHERE rolcanlogin AND NOT rolsuper AND NOT rolreplication ORDER BY 1" ;;
    list) pg -l ;;
    roles) pg -c '\du' ;;
    clusters) pg_lsclusters ;;
    create) runuser -u postgres -- createdb "$ARG_DATABASE" ;;
    user|password)
        IFS= read -r password
        [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
        op=CREATE
        if [[ $1 == password ]]; then
            op=ALTER
            [[ $(pg -Atc "SELECT count(*) FROM pg_roles WHERE rolname='$ARG_USER' AND rolcanlogin AND NOT rolsuper AND NOT rolreplication") == 1 ]] || exit 2
        fi
        printf "%s USER \"%s\" PASSWORD '%s';\n" "$op" "$ARG_USER" "$password" | pg ;;
    tables) pg -d "$ARG_DATABASE" -c "SELECT schemaname,relname,pg_size_pretty(pg_total_relation_size(relid)) AS total_size FROM pg_stat_user_tables ORDER BY pg_total_relation_size(relid) DESC LIMIT 500" ;;
    revoke)
        [[ $(pg -Atc "SELECT count(*) FROM pg_roles WHERE rolname='$ARG_USER' AND rolcanlogin AND NOT rolsuper AND NOT rolreplication") == 1 ]] || exit 2
        pg -c "REVOKE CONNECT ON DATABASE \"$ARG_DATABASE\" FROM \"$ARG_USER\""
        pg -c "SELECT has_database_privilege('$ARG_USER','$ARG_DATABASE','CONNECT') AS effective_connect" ;;
    grant) pg -c "GRANT CONNECT ON DATABASE \"$ARG_DATABASE\" TO \"$ARG_USER\"" ;;
    backup|dump) backup "$1" ;;
    drop) backup dump; runuser -u postgres -- dropdb "$ARG_DATABASE" ;;
    restore)
        [[ $ARG_ARCHIVE =~ ^postgresql-db-[a-z0-9_-]+\.dump$ && ! -L "$backup_dir/$ARG_ARCHIVE" ]] || exit 2
        [[ $(pg -d "$ARG_DATABASE" -Atc "SELECT count(*) FROM pg_class WHERE relnamespace IN (SELECT oid FROM pg_namespace WHERE nspname NOT LIKE 'pg_%' AND nspname <> 'information_schema')") == 0 ]] || { echo "Restore requires an empty database" >&2; exit 1; }
        runuser -u postgres -- pg_restore --exit-on-error -1 -d "$ARG_DATABASE" < "$backup_dir/$ARG_ARCHIVE" ;;
    *)
        if [[ "$(armilore_pkg_family)" == "dnf" ]]; then
            if [[ "$1" == "install" ]]; then
                native install postgresql-server "" postgresql
                if [[ ! -f /var/lib/pgsql/data/PG_VERSION ]] && command -v postgresql-setup >/dev/null 2>&1; then
                    postgresql-setup --initdb || true
                fi
                systemctl enable --now postgresql
            else
                native "$1" postgresql-server postgresql
            fi
        else
            native "$1" postgresql postgresql
        fi ;;
esac
