#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/sql.sh
client="mariadb"
dump="mariadb-dump"
if ! command -v mariadb >/dev/null 2>&1 && command -v mysql >/dev/null 2>&1; then client="mysql"; fi
if ! command -v mariadb-dump >/dev/null 2>&1 && command -v mysqldump >/dev/null 2>&1; then dump="mysqldump"; fi
sql_service "$1" mariadb mariadb-server mariadb "$client" "$dump"
