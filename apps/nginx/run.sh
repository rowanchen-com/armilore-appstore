#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh

case "${ARMILORE_DEPLOYMENT:-standalone}" in
    standalone) source ./scripts/standalone.sh ;;
    system) source ./scripts/system.sh ;;
    *) echo 'Unsupported deployment' >&2; exit 2 ;;
esac
