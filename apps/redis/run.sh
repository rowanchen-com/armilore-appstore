#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
pkg="redis-server"
unit="redis-server"
if [[ "$(armilore_pkg_family)" == "dnf" ]]; then
    pkg="redis"
    unit="redis"
fi
case "$1" in
    info) redis-cli -e INFO ;;
    memory) redis-cli -e MEMORY STATS ;;
    snapshot) redis-cli -e BGSAVE ;;
    keys) redis-cli -e SCAN "$ARG_CURSOR" COUNT 100 ;;
    backup) prepare_backup; dest="$backup_dir/redis-$stamp.rdb"; trap 'rm -f "$dest.part"' EXIT; redis-cli -e --rdb "$dest.part"; mv "$dest.part" "$dest"; echo "$dest" ;;
    *) native "$1" "$pkg" "$unit" ;;
esac
