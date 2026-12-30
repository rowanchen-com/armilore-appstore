#!/usr/bin/env bash
# MySQL and MariaDB, local socket authentication. No passwords in argv.
mysql_check_idle() {
    local client="$1" count
    count=$("$client" -BN -e "SELECT COUNT(*) FROM information_schema.PROCESSLIST
        WHERE DB='$ARG_DATABASE' AND ID<>CONNECTION_ID()") || return 1
    [[ $count == 0 ]] || { echo "Database is still in use" >&2; return 1; }
}

sql_service() {
    local op="$1" engine="$2" client="$3" dump="$4"
    if [[ -v ARG_DATABASE ]]; then
        [[ $ARG_DATABASE =~ ^[a-z][a-z0-9_]{0,47}$ ]] || exit 2
        case "$ARG_DATABASE" in mysql|information_schema|performance_schema|sys) exit 2;; esac
    fi
    if [[ -v ARG_USER ]]; then
        [[ $ARG_USER =~ ^[a-z][a-z0-9_]{0,30}$ && ! $ARG_USER =~ ^(root|mysql|mariadb|rdsadmin)$ ]] || exit 2
    fi
    local permissions pattern setting password
    local create_db="CREATE DATABASE \`${ARG_DATABASE:-}\` CHARACTER SET utf8mb4"
    if [[ $op == user || $op == provision || $op == password ]]; then
        IFS= read -r password || return 2
        [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || return 2
    fi
    case "$op" in
        user|provision)
            local taken
            taken=$("$client" -BN -e "SELECT EXISTS(SELECT 1 FROM mysql.user WHERE HEX(User)=HEX('$ARG_USER') AND Host='localhost')") || return 1
            if [[ $taken != 0 ]]; then
                echo '[sql exists]'
                return 2
            fi ;;
        grant|revoke|password|drop-user)
            [[ $("$client" -BN -e "SELECT 1 FROM mysql.user WHERE HEX(User)=HEX('$ARG_USER') AND Host='localhost'
                AND Super_priv='N' AND Grant_priv='N' AND Create_user_priv='N'") == 1 ]] || return 2 ;;
    esac
    if [[ $op == user || $op == provision || $op == grant ]]; then
        case "${ARG_PRIVILEGE:-readonly}" in
            readonly) permissions=SELECT ;;
            readwrite) permissions="SELECT, INSERT, UPDATE, DELETE" ;;
            all) permissions="ALL PRIVILEGES" ;;
            *) return 2 ;;
        esac
    fi
    if [[ $op == user || $op == provision || $op == grant || $op == revoke ]]; then
        pattern=$ARG_DATABASE
        if [[ $pattern == *_* ]]; then
            setting=$("$client" -BN -e "SHOW GLOBAL VARIABLES WHERE Variable_name = 'partial_revokes'") || return 1
            case "$setting" in
                ''|$'partial_revokes\tOFF'|$'partial_revokes\t0') pattern=${ARG_DATABASE//_/\\_} ;;
                $'partial_revokes\tON'|$'partial_revokes\t1') ;;
                *) return 2 ;;
            esac
        fi
        if [[ $op == provision ]]; then
            "$client" -e "$create_db" || return 1
            echo '[sql created]'
        else
            "$client" -e "USE \`$ARG_DATABASE\`" || return 1
        fi
    fi
    case "$op" in
        inventory) "$client" -BN -e "SELECT SCHEMA_NAME,DEFAULT_CHARACTER_SET_NAME,DEFAULT_COLLATION_NAME FROM information_schema.SCHEMATA WHERE SCHEMA_NAME NOT IN ('sys','mysql','performance_schema','information_schema') ORDER BY 1" ;;
        inventory_accounts)
            "$client" -BN -e "SELECT u.User,u.Host,COALESCE(GROUP_CONCAT(DISTINCT REPLACE(d.Db,CONCAT(CHAR(92),'_'),'_') ORDER BY d.Db SEPARATOR ', '),'-') FROM mysql.user u LEFT JOIN mysql.db d ON d.User=u.User AND d.Host=u.Host WHERE u.Host='localhost' AND u.User NOT IN ('root','mysql','mariadb','rdsadmin','') AND u.User NOT LIKE 'mysql.%' AND u.User NOT LIKE 'mariadb.%' GROUP BY u.User,u.Host ORDER BY u.User" ;;
        tables)
            "$client" -e "SELECT TABLE_NAME,ENGINE,TABLE_ROWS,ROUND((DATA_LENGTH+INDEX_LENGTH)/1048576,2) AS total_mib FROM information_schema.tables WHERE TABLE_SCHEMA='$ARG_DATABASE' ORDER BY DATA_LENGTH+INDEX_LENGTH DESC LIMIT 500" ;;
        revoke)
            "$client" -e "REVOKE ALL PRIVILEGES ON \`$pattern\`.* FROM '$ARG_USER'@'localhost'" ;;
        grant)
            "$client" -e "GRANT $permissions ON \`$pattern\`.* TO '$ARG_USER'@'localhost'" ;;
        drop-user) "$client" -e "DROP USER '$ARG_USER'@'localhost'" ;;
        list) "$client" -e 'SHOW DATABASES' ;;
        users) "$client" -e 'SELECT user,host FROM mysql.user' ;;
        create) "$client" -e "$create_db" ;;
        user|provision)
            printf "CREATE USER '%s'@'localhost' IDENTIFIED BY '%s' ACCOUNT LOCK;\n" "$ARG_USER" "$password" | "$client" || return 1
            if ! "$client" -e "GRANT $permissions ON \`$pattern\`.* TO '$ARG_USER'@'localhost';
                ALTER USER '$ARG_USER'@'localhost' ACCOUNT UNLOCK"; then
                "$client" -e "DROP USER '$ARG_USER'@'localhost'" || echo '[sql check]'
                return 1
            fi ;;
        password)
            printf "ALTER USER '%s'@'localhost' IDENTIFIED BY '%s';\n" "$ARG_USER" "$password" | "$client" ;;
        backup|dump|drop)
            if [[ $op == drop ]]; then mysql_check_idle "$client" || return 1; fi
            prepare_backup || return 1
            trap 'rm -f -- "$dest.part" "$dest.sha256.part"' EXIT
            if [[ $op == backup ]]; then
                dest="$backup_dir/$engine-all-$stamp-sha256.sql"
                "$dump" --single-transaction --quick --routines --events --triggers --all-databases > "$dest.part" || return 1
            else
                dest="$backup_dir/$engine-db-$ARG_DATABASE-$stamp-sha256.sql"
                local -a dump_flags
                mysql_database_flags
                "$dump" "${dump_flags[@]}" --routines --events --triggers "$ARG_DATABASE" > "$dest.part" || return 1
            fi
            publish_backup "$dest" || return 1
            if [[ $op != backup ]]; then verify_backup "$dest" required || return 1; fi
            if [[ $op == drop ]]; then
                mysql_check_idle "$client" || return 1
                "$client" -e "DROP DATABASE \`$ARG_DATABASE\`"
            fi ;;
        restore)
            [[ $ARG_ARCHIVE =~ ^$engine-db-[a-z0-9_-]+\.sql$ && ! -L "$backup_dir/$ARG_ARCHIVE" ]] || exit 2
            verify_backup "$backup_dir/$ARG_ARCHIVE" required
            case "${ARG_TARGET_MODE:-existing}" in
                existing) ;;
                create)
                    "$client" -e "CREATE DATABASE \`$ARG_DATABASE\` CHARACTER SET utf8mb4" || exit 1
                    echo "Created $ARG_DATABASE. If import fails the new database will be retained." ;;
                *) exit 2 ;;
            esac
            # Views, events and stored routines also make the destination non-empty.
            [[ $("$client" -BN "$ARG_DATABASE" -e "SELECT NOT (
                EXISTS (SELECT 1 FROM information_schema.tables WHERE table_schema=DATABASE())
                OR EXISTS (SELECT 1 FROM information_schema.routines WHERE routine_schema=DATABASE())
                OR EXISTS (SELECT 1 FROM information_schema.events WHERE event_schema=DATABASE()))") == 1 ]] ||
                { echo "Restore requires an existing empty database" >&2; exit 1; }
            "$client" --binary-mode --local-infile=0 --skip-reconnect --max-allowed-packet=1G "$ARG_DATABASE" < "$backup_dir/$ARG_ARCHIVE" ;;
        *) return 2 ;;
    esac
}
