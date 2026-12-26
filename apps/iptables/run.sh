#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh

case "$1" in
    detect|versions|install|upgrade) native "$1" iptables "" ;;
    *) exit 2 ;;
esac
