#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
source ../shared/scripts/project.sh
pkg="golang-go"
if [[ "$(armilore_pkg_family)" == "dnf" ]]; then
    pkg="golang"
fi
project_runtime "$1" golang "$pkg"
