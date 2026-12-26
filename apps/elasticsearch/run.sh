#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
product=elasticsearch
source ../shared/scripts/binary.sh "$@"
