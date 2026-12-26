#!/usr/bin/env bash
unit="mysql"
if [[ "$(armilore_pkg_family)" == "dnf" ]]; then
    unit="mysqld"
fi
sql_service "$1" mysql mysql-server "$unit" mysql mysqldump
