#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/sql.sh

if [[ ${ARMILORE_DEPLOYMENT:-standalone} == system ]]; then
    source ./scripts/system.sh "$@"
else
    source ./scripts/standalone.sh "$@"
fi
