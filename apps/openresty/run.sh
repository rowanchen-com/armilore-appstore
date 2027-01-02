#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/container.sh
source ../shared/scripts/web.sh

web_compose_app "$1" openresty /usr/local/openresty/nginx/conf /usr/local/openresty/nginx/modules
