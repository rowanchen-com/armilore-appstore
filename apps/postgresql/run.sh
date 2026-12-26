#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
product=postgresql
default_port=5432
executable=bin/postgres
source ../shared/scripts/service.sh

runtime_preflight() {
    if (( existing )); then
        [[ -s $data/PG_VERSION && $(<"$data/PG_VERSION") == "${ver%%.*}" && -s $conf/pgpass ]]
        if [[ -n $(ls -A "$data/pg_tblspc") || -L $data/pg_wal ]]; then
            echo "External tablespaces or WAL require a separate coordinated backup" >&2
            exit 2
        fi
        ARG_EXTENSIONS="$(<"$conf/extensions")"
    else
        IFS= read -r password || true
        [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
    fi
    local module
    local -a modules
    IFS=, read -ra modules <<< "${ARG_EXTENSIONS:-}"
    for module in "${modules[@]}"; do
        [[ $module =~ ^(vector|pg_cron|pg_repack|pg_partman|hypopg|orafce|pg_ivm|pgaudit|http)$ ]] || exit 2
    done
}
runtime_stage() { source_stage; }

runtime_init() {
    (umask 077
     printf '%s\n' "$password" > "$conf/init.password"
     printf '127.0.0.1:*:*:postgres:%s\n' "${password//:/\\:}" > "$conf/pgpass")
    chgrp "$account" "$conf/init.password"
    chmod 0640 "$conf/init.password"
    runuser -u "$account" -- "$runtime/bin/initdb" -D "$data" -U postgres --encoding=UTF8 \
        --locale=C --auth=scram-sha-256 --pwfile="$conf/init.password"
    rm -f -- "$conf/init.password"
    printf '%s\n' "${ARG_EXTENSIONS:-}" > "$conf/extensions"
    local preload="" mod
    for mod in pg_cron pgaudit pg_ivm; do
        if [[ ,${ARG_EXTENSIONS:-}, == *",$mod,"* ]]; then preload+="${preload:+,}$mod"; fi
    done
    cat > "$conf/postgresql.conf" <<EOF
listen_addresses = '127.0.0.1'
port = $port
unix_socket_directories = '$service_dir/run'
password_encryption = 'scram-sha-256'
shared_preload_libraries = '$preload'
max_connections = 100
shared_buffers = '128MB'
work_mem = '4MB'
maintenance_work_mem = '64MB'
log_min_duration_statement = 1000
EOF
    printf "\ninclude = '%s/postgresql.conf'\n" "$conf" >> "$data/postgresql.conf"
}
runtime_configure() {
    service_unit "$runtime/bin/postgres -D $data"
}
pg_cmd() {
    local cmd="$1"
    shift
    PGPASSFILE="$conf/pgpass" PGHOST=127.0.0.1 PGPORT="$(<"$port_file")" PGUSER=postgres \
        PGCONNECT_TIMEOUT=4 PGDATABASE=postgres "$runtime/bin/$cmd" "$@"
}
sql() { pg_cmd psql -X -w -v ON_ERROR_STOP=1 -Aqt -F $'\t' "$@"; }
runtime_ready() { [[ $(sql -c 'SELECT 1' 2>/dev/null) == 1 ]]; }

pg_backup() (
    prepare_backup
    local dest
    if [[ $1 == backup ]]; then dest="$backup_dir/postgresql-all-$stamp.sql.gz"
    else dest="$backup_dir/postgresql-db-$ARG_DATABASE-$stamp.dump"; fi
    trap 'rm -f -- "$dest.part"' EXIT
    if [[ $1 == backup ]]; then
        pg_cmd pg_dumpall -w | gzip -c > "$dest.part"
        gzip -t "$dest.part"
    else
        pg_cmd pg_dump -w -Fc -d "$ARG_DATABASE" -f "$dest.part"
        pg_cmd pg_restore --list "$dest.part" >/dev/null
    fi
    [[ -s $dest.part ]]
    mv "$dest.part" "$dest"
    echo "$dest"
)

runtime_action() {
    local op="$1" pw grant_sql
    if [[ -v ARG_DATABASE ]]; then
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ && ! $ARG_DATABASE =~ ^(postgres|template[01])$ ]] || exit 2
    fi
    if [[ -v ARG_USER ]]; then
        [[ $ARG_USER =~ ^[a-z][a-z0-9_]{0,30}$ && ! $ARG_USER =~ ^(postgres$|pg_|public$) ]] || exit 2
        if [[ $op != user ]]; then
            [[ $(sql -c "SELECT 1 FROM pg_roles WHERE rolname='$ARG_USER' AND rolcanlogin AND NOT (rolsuper OR rolcreaterole OR rolreplication OR rolbypassrls)") == 1 ]] || exit 2
        fi
    fi
    case "$op" in
        inventory|list)
            sql -c "SELECT datname,pg_get_userbyid(datdba),pg_encoding_to_char(encoding),pg_size_pretty(pg_database_size(oid)) FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres' ORDER BY 1" ;;
        inventory_accounts|users)
            sql -c "SELECT r.rolname, COALESCE(string_agg(d.datname,', ' ORDER BY d.datname),'-'), COALESCE(r.rolvaliduntil::text,'-') FROM pg_roles r LEFT JOIN pg_database d ON NOT d.datistemplate AND d.datname <> 'postgres' AND has_database_privilege(r.oid,d.oid,'CONNECT') WHERE r.rolcanlogin AND r.rolname <> 'postgres' GROUP BY r.rolname,r.rolvaliduntil ORDER BY 1" ;;
        tables)
            sql -d "$ARG_DATABASE" -c "SELECT schemaname,relname,n_live_tup,pg_size_pretty(pg_total_relation_size(relid)) FROM pg_stat_user_tables ORDER BY pg_total_relation_size(relid) DESC LIMIT 500" ;;
        create)
            sql -c "CREATE DATABASE \"$ARG_DATABASE\" ENCODING 'UTF8' TEMPLATE template0"
            sql -c "REVOKE CONNECT ON DATABASE \"$ARG_DATABASE\" FROM PUBLIC" ;;
        grant|user)
            grant_sql="GRANT CONNECT,TEMPORARY ON DATABASE \"$ARG_DATABASE\" TO \"$ARG_USER\";
                GRANT USAGE,CREATE ON SCHEMA public TO \"$ARG_USER\";
                GRANT ALL ON ALL TABLES IN SCHEMA public TO \"$ARG_USER\";
                GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO \"$ARG_USER\";"
            {
                echo BEGIN\;
                if [[ $op == user ]]; then
                    IFS= read -r pw || true
                    [[ $pw =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
                    printf "CREATE ROLE \"%s\" LOGIN PASSWORD '%s';\n" "$ARG_USER" "$pw"
                fi
                printf '%s\nCOMMIT;\n' "$grant_sql"
            } | sql -d "$ARG_DATABASE" ;;
        password)
            IFS= read -r pw || true
            [[ $pw =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
            printf "ALTER ROLE \"%s\" PASSWORD '%s';\n" "$ARG_USER" "$pw" | sql ;;
        revoke)
            sql -d "$ARG_DATABASE" -c "REVOKE CONNECT,TEMPORARY ON DATABASE \"$ARG_DATABASE\" FROM \"$ARG_USER\";
                REVOKE ALL ON SCHEMA public FROM \"$ARG_USER\";
                REVOKE ALL ON ALL TABLES IN SCHEMA public FROM \"$ARG_USER\";
                REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM \"$ARG_USER\";" ;;
        extensions) sql -c "SELECT name,default_version,installed_version FROM pg_available_extensions ORDER BY name" ;;
        enable-extension)
            [[ $ARG_EXTENSION =~ ^(pgcrypto|hstore|uuid-ossp|citext|pg_trgm|vector|pg_cron|pg_repack|pg_partman|hypopg|orafce|pg_ivm|pgaudit|http)$ ]] || exit 2
            if [[ $ARG_EXTENSION == pg_cron ]]; then
                sql -c 'CREATE EXTENSION IF NOT EXISTS pg_cron'
            else
                sql -d "$ARG_DATABASE" -c "CREATE EXTENSION IF NOT EXISTS \"$ARG_EXTENSION\""
            fi ;;
        dump|backup) pg_backup "$op" ;;
        drop) pg_backup drop; sql -c "DROP DATABASE \"$ARG_DATABASE\"" ;;
        restore)
            [[ $ARG_ARCHIVE =~ ^postgresql-db-[a-z0-9_-]+\.dump$ && -f $backup_dir/$ARG_ARCHIVE && ! -L $backup_dir/$ARG_ARCHIVE ]] || exit 2
            [[ $(sql -d "$ARG_DATABASE" -c 'SELECT count(*) FROM pg_stat_user_tables') == 0 ]] || exit 2
            pg_cmd pg_restore -w --exit-on-error --single-transaction --no-owner --no-acl -d "$ARG_DATABASE" "$backup_dir/$ARG_ARCHIVE" ;;
        *) exit 2 ;;
    esac
}
service_action "$1"
