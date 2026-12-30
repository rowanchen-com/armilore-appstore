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
    local preload="pg_stat_statements" mod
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
pg_environment() {
    unset PGHOSTADDR PGSERVICE PGPASSWORD PGOPTIONS
    PGPORT="$(<"$port_file")"
    export PGPASSFILE="$conf/pgpass" PGHOST=127.0.0.1 PGPORT PGUSER=postgres
    export PGCONNECT_TIMEOUT=4 PGDATABASE=postgres PGCLIENTENCODING=UTF8
}
pg_cmd() (
    local cmd="$1"
    shift
    pg_environment
    exec "$runtime/bin/$cmd" "$@"
)
sql() { pg_cmd psql -X -w -v ON_ERROR_STOP=1 -Aqt -F $'\t' "$@"; }
# Initialize diagnostics once, never on restart or on an existing data directory.
runtime_first_start() {
    sql -d postgres -c 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements'
}
runtime_ready() { [[ $(sql -c 'SELECT 1' 2>/dev/null) == 1 ]]; }

pg_backup() (
    prepare_backup || exit 1
    local dest
    if [[ $1 == backup ]]; then dest="$backup_dir/postgresql-all-$stamp-sha256.sql.gz"
    else dest="$backup_dir/postgresql-db-$ARG_DATABASE-$stamp-sha256.dump"; fi
    trap 'rm -f -- "$dest.part" "$dest.sha256.part"' EXIT
    if [[ $1 == backup ]]; then
        pg_cmd pg_dumpall -w | gzip -c > "$dest.part" || exit 1
        gzip -t "$dest.part" || exit 1
    else
        pg_cmd pg_dump -w -Fc -d "$ARG_DATABASE" -f "$dest.part" || exit 1
        pg_cmd pg_restore --list "$dest.part" >/dev/null || exit 1
    fi
    publish_backup "$dest" || exit 1
    if [[ $1 != backup ]]; then verify_backup "$dest" required; fi
)

pg_idle_database() {
    sql -c "SELECT d.oid FROM pg_database d WHERE d.datname='$ARG_DATABASE'
        AND NOT d.datistemplate AND d.datallowconn
        AND NOT EXISTS (SELECT FROM pg_stat_activity WHERE datid=d.oid)"
}

pg_create() {
    sql -c "CREATE DATABASE \"$ARG_DATABASE\" ENCODING 'UTF8' TEMPLATE template0" || return 1
    if [[ ${1:-} == provision ]]; then echo '[sql created]'; fi
    sql -c "REVOKE CONNECT ON DATABASE \"$ARG_DATABASE\" FROM PUBLIC" || return 1
}

runtime_action() {
    local op="$1" pw grant_sql
    if [[ -v ARG_DATABASE && ( $op == inventory_diagnostics || $op == inventory_repack ) ]]; then
        [[ $ARG_DATABASE =~ ^[a-zA-Z0-9_.][a-zA-Z0-9_.-]{0,62}$ && ! $ARG_DATABASE =~ ^(postgres|template[01])$ ]] || exit 2
    elif [[ -v ARG_DATABASE ]]; then
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ && ! $ARG_DATABASE =~ ^(postgres|template[01])$ ]] || exit 2
    fi
    if [[ -v ARG_USER ]]; then
        [[ $ARG_USER =~ ^[a-z][a-z0-9_]{0,30}$ && ! $ARG_USER =~ ^(postgres$|pg_|public$) ]] || exit 2
        if [[ $op == user || $op == provision ]]; then
            local taken
            taken=$(sql -c "SELECT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='$ARG_USER')::int") || return 1
            if [[ $taken != 0 ]]; then
                echo '[sql exists]'
                return 2
            fi
        else
            [[ $(sql -c "SELECT 1 FROM pg_roles WHERE rolname='$ARG_USER' AND rolcanlogin AND NOT (rolsuper OR rolcreaterole OR rolcreatedb OR rolreplication OR rolbypassrls)") == 1 ]] || exit 2
        fi
    fi
    if [[ $op == user || $op == provision || $op == password ]]; then
        IFS= read -r pw || return 2
        [[ $pw =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || return 2
    fi
    case "$op" in
        inventory_export)
            [[ -n ${ARG_DATABASE:-} ]] || exit 2
            pg_environment
            exec "$runtime/bin/pg_dump" -w -Fc --no-owner --no-acl --no-tablespaces --no-subscriptions --no-publications -d "$ARG_DATABASE" ;;
        inventory_import)
            [[ -n ${ARG_DATABASE:-} ]] || exit 2
            pg_environment
            case "$ARG_FORMAT" in
                sql) exec "$runtime/bin/psql" -X -w -q -v ON_ERROR_STOP=1 --single-transaction -d "$ARG_DATABASE" -f - ;;
                copy) exec "$runtime/bin/pg_restore" -w --exit-on-error --single-transaction --no-owner --no-acl --no-tablespaces -d "$ARG_DATABASE" ;;
                dump) exec "$runtime/bin/pg_restore" -w --exit-on-error --single-transaction --no-owner --no-acl -d "$ARG_DATABASE" ;;
                *) exit 2 ;;
            esac ;;
        inventory_diagnostics)
            pg_environment
            if [[ -x $runtime/bin/pg_repack ]]; then
                export PGOPTIONS='-c armilore.repack=on'
            else
                export PGOPTIONS='-c armilore.repack=off'
            fi
            exec "$runtime/bin/psql" -X -w -v ON_ERROR_STOP=1 -Aqt -F $'\t' -d "${ARG_DATABASE:-postgres}" -f - ;;
        inventory_repack)
            [[ -x $runtime/bin/pg_repack && -n ${ARG_RELATION:-} && -n ${ARG_DATABASE:-} ]] || exit 2
            pg_environment
            export LC_ALL=C
            exec "$runtime/bin/pg_repack" --no-password --no-kill-backend --wait-timeout=5 \
                --dbname="$ARG_DATABASE" --table="$ARG_RELATION" ;;
        inventory|list)
            sql -c "SELECT datname,pg_get_userbyid(datdba),pg_encoding_to_char(encoding),pg_size_pretty(pg_database_size(oid)) FROM pg_database WHERE NOT datistemplate AND datname <> 'postgres' ORDER BY 1" ;;
        inventory_accounts|users)
            sql -c "SELECT r.rolname, COALESCE(string_agg(d.datname,', ' ORDER BY d.datname),'-'), COALESCE(r.rolvaliduntil::text,'-') FROM pg_roles r LEFT JOIN pg_database d ON NOT d.datistemplate AND d.datname <> 'postgres' AND has_database_privilege(r.oid,d.oid,'CONNECT') WHERE r.rolcanlogin AND r.rolname <> 'postgres' GROUP BY r.rolname,r.rolvaliduntil ORDER BY 1" ;;
        tables)
            sql -d "$ARG_DATABASE" -c "SELECT schemaname,relname,n_live_tup,pg_size_pretty(pg_total_relation_size(relid)) FROM pg_stat_user_tables ORDER BY pg_total_relation_size(relid) DESC LIMIT 500" ;;
        create) pg_create ;;
        grant|user|provision)
            local db_access=CONNECT schema_access=USAGE tables sequences
            case "${ARG_PRIVILEGE:-readonly}" in
                readonly) tables=SELECT; sequences=SELECT ;;
                readwrite) tables="SELECT, INSERT, UPDATE, DELETE"; sequences="USAGE, SELECT" ;;
                all) db_access="ALL PRIVILEGES"; schema_access="USAGE, CREATE"; tables="ALL PRIVILEGES"; sequences="ALL PRIVILEGES" ;;
                *) return 2 ;;
            esac
            if [[ $op == provision ]]; then
                pg_create provision || return 1
            fi
            grant_sql="GRANT $db_access ON DATABASE \"$ARG_DATABASE\" TO \"$ARG_USER\";
                GRANT $schema_access ON SCHEMA public TO \"$ARG_USER\";
                GRANT $tables ON ALL TABLES IN SCHEMA public TO \"$ARG_USER\";
                GRANT $sequences ON ALL SEQUENCES IN SCHEMA public TO \"$ARG_USER\";
                ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT $tables ON TABLES TO \"$ARG_USER\";
                ALTER DEFAULT PRIVILEGES IN SCHEMA public GRANT $sequences ON SEQUENCES TO \"$ARG_USER\";"
            {
                echo 'BEGIN; SET LOCAL search_path=pg_catalog;'
                if [[ $op != grant ]]; then
                    printf "CREATE ROLE \"%s\" LOGIN PASSWORD '%s';\n" "$ARG_USER" "$pw"
                fi
                printf '%s\nCOMMIT;\n' "$grant_sql"
            } | sql -d "$ARG_DATABASE" ;;
        password)
            printf "ALTER ROLE \"%s\" PASSWORD '%s';\n" "$ARG_USER" "$pw" | sql ;;
        drop-user) sql -c "DROP ROLE \"$ARG_USER\"" ;;
        revoke)
            sql -d "$ARG_DATABASE" -c "SET LOCAL search_path=pg_catalog;
                DO \$guard\$
                DECLARE uid oid := '$ARG_USER'::regrole;
                BEGIN
                    IF EXISTS (SELECT FROM pg_database WHERE datname=current_database() AND datdba=uid)
                        OR EXISTS (SELECT FROM pg_namespace WHERE nspname='public' AND nspowner=uid)
                        OR EXISTS (SELECT FROM pg_class WHERE relnamespace='public'::regnamespace AND relowner=uid) THEN
                        RAISE EXCEPTION 'role owns objects';
                    END IF;
                END;
                \$guard\$;
                ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL PRIVILEGES ON TABLES FROM \"$ARG_USER\";
                ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL PRIVILEGES ON SEQUENCES FROM \"$ARG_USER\";
                REVOKE ALL PRIVILEGES ON DATABASE \"$ARG_DATABASE\" FROM \"$ARG_USER\";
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
        drop)
            local oid
            oid=$(pg_idle_database)
            [[ $oid =~ ^[0-9]+$ ]] || { echo 'Database unavailable or in use' >&2; return 1; }
            pg_backup drop || return 1
            [[ $(pg_idle_database) == "$oid" ]] || { echo 'Database changed or in use' >&2; return 1; }
            sql -c "DROP DATABASE \"$ARG_DATABASE\"" ;;
        restore)
            [[ $ARG_ARCHIVE =~ ^postgresql-db-[a-z0-9_-]+\.dump$ && -f $backup_dir/$ARG_ARCHIVE && ! -L $backup_dir/$ARG_ARCHIVE ]] || exit 2
            verify_backup "$backup_dir/$ARG_ARCHIVE" required
            pg_cmd pg_restore --list "$backup_dir/$ARG_ARCHIVE" >/dev/null
            case "${ARG_TARGET_MODE:-existing}" in
                existing) ;;
                create)
                    pg_create || exit 1
                    echo "Created $ARG_DATABASE. If import fails the new database will be retained." ;;
                *) exit 2 ;;
            esac
            # A database with views, functions, sequences or custom schemas is not empty.
            [[ $(sql -d "$ARG_DATABASE" -c "SELECT NOT (
                EXISTS (SELECT 1 FROM pg_namespace WHERE nspname !~ '^pg_' AND nspname NOT IN ('public','information_schema'))
                OR EXISTS (SELECT 1 FROM pg_depend WHERE refclassid='pg_namespace'::regclass AND refobjid='public'::regnamespace)
                OR EXISTS (SELECT 1 FROM pg_extension WHERE extname<>'plpgsql')
                OR EXISTS (SELECT 1 FROM pg_largeobject_metadata))") == t ]] ||
                { echo "Restore requires an existing empty database" >&2; exit 1; }
            pg_cmd pg_restore -w --exit-on-error --single-transaction --no-owner --no-acl -d "$ARG_DATABASE" "$backup_dir/$ARG_ARCHIVE" ;;
        *) exit 2 ;;
    esac
}
service_action "$1"
