#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/sql.sh
product=mariadb
source ../shared/scripts/mysql.sh "$@"
