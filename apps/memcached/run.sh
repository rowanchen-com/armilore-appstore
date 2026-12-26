#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
product=memcached
source ../shared/scripts/cache.sh "$@"
