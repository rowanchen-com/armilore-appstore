#!/usr/bin/env bash
# MySQL and MariaDB, local socket authentication. No passwords in argv.
sql_service() {
    local op="$1" engine="$2" package="$3" unit="$4" client="$5" dump="$6"
    if [[ -v ARG_DATABASE ]]; then
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ ]] || exit 2
        case "$ARG_DATABASE" in mysql|information_schema|performance_schema|sys) exit 2;; esac
    fi
    if [[ -v ARG_USER ]]; then
        [[ $ARG_USER =~ ^[a-z][a-z0-9_]{0,30}$ && $ARG_USER != root && $ARG_USER != mysql ]] || exit 2
    fi
    case "$op" in
        inventory) "$client" -BN -e "SELECT SCHEMA_NAME,DEFAULT_CHARACTER_SET_NAME,DEFAULT_COLLATION_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME NOT IN ('sys','mysql','performance_schema','information_schema') ORDER BY 1" ;;
        inventory_accounts)
            "$client" -BN -e "SELECT u.User,u.Host,COALESCE(GROUP_CONCAT(DISTINCT d.Db ORDER BY d.Db SEPARATOR ', '),'-') FROM mysql.user u LEFT JOIN mysql.db d ON d.User=u.User AND d.Host=u.Host WHERE u.Host='localhost' AND u.User NOT IN ('root','mysql','') AND u.User NOT LIKE 'mysql.%' AND u.User NOT LIKE 'mariadb.%' GROUP BY u.User,u.Host ORDER BY u.User" ;;
        tables)
            "$client" -e "SELECT TABLE_NAME,ENGINE,TABLE_ROWS,ROUND((DATA_LENGTH+INDEX_LENGTH)/1048576,2) AS total_mib FROM information_schema.tables WHERE TABLE_SCHEMA='$ARG_DATABASE' ORDER BY DATA_LENGTH+INDEX_LENGTH DESC LIMIT 500" ;;
        revoke)
            "$client" -e "USE \`$ARG_DATABASE\`"
            "$client" -e "REVOKE ALL PRIVILEGES ON \`${ARG_DATABASE//_/\\_}\`.* FROM '$ARG_USER'@'localhost'" ;;
        grant)
            "$client" -e "USE \`$ARG_DATABASE\`"
            "$client" -e "GRANT ALL ON \`${ARG_DATABASE//_/\\_}\`.* TO '$ARG_USER'@'localhost'" ;;
        list) "$client" -e 'SHOW DATABASES' ;;
        users) "$client" -e 'SELECT user,host FROM mysql.user' ;;
        create) "$client" -e "CREATE DATABASE \`$ARG_DATABASE\` CHARACTER SET utf8mb4" ;;
        user|password)
            local password
            IFS= read -r password
            [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
            if [[ $op == user ]]; then
                "$client" -e "USE \`$ARG_DATABASE\`"
                printf "CREATE USER '%s'@'localhost' IDENTIFIED BY '%s';\n" "$ARG_USER" "$password" | "$client"
                if ! "$client" -e "GRANT ALL ON \`${ARG_DATABASE//_/\\_}\`.* TO '$ARG_USER'@'localhost'"; then
                    "$client" -e "DROP USER '$ARG_USER'@'localhost'"
                    exit 1
                fi
            else
                printf "ALTER USER '%s'@'localhost' IDENTIFIED BY '%s';\n" "$ARG_USER" "$password" | "$client"
            fi ;;
        backup|dump|drop)
            prepare_backup
            trap 'rm -f -- "$dest.part"' EXIT
            if [[ $op == backup ]]; then
                dest="$backup_dir/$engine-all-$stamp.sql"
                "$dump" --single-transaction --routines --events --all-databases > "$dest.part"
            else
                dest="$backup_dir/$engine-db-$ARG_DATABASE-$stamp.sql"
                "$dump" --single-transaction --routines --events "$ARG_DATABASE" > "$dest.part"
            fi
            test -s "$dest.part"
            mv "$dest.part" "$dest"
            echo "$dest"
            if [[ $op == drop ]]; then "$client" -e "DROP DATABASE \`$ARG_DATABASE\`"; fi ;;
        restore)
            [[ $ARG_ARCHIVE =~ ^$engine-db-[a-z0-9_-]+\.sql$ && ! -L "$backup_dir/$ARG_ARCHIVE" ]] || exit 2
            [[ $("$client" -BN -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$ARG_DATABASE'") == 0 ]] || { echo "Restore requires an empty database" >&2; exit 1; }
            "$client" --binary-mode "$ARG_DATABASE" < "$backup_dir/$ARG_ARCHIVE" ;;
        *) native "$op" "$package" "$unit" ;;
    esac
}
