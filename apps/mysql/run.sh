#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/sql.sh
unit="mysql"
if [[ "$(armilore_pkg_family)" == "dnf" ]]; then
    unit="mysqld"
fi
sql_service "$1" mysql mysql-server "$unit" mysql mysqldump
