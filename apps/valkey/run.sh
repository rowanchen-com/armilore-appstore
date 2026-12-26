#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
product=valkey
source ../shared/scripts/cache.sh "$@"
