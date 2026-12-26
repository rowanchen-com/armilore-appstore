#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
product=clickhouse
source ../shared/scripts/binary.sh "$@"
