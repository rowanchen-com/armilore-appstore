#!/usr/bin/env bash
# Sourced by native Linux builds. Only the catalog decides which runtime version to build.
set -euo pipefail
export LC_ALL=C

prepare_build() {
    local product="$1" version="$2"
    ARCH="${TARGET_ARCH:?Set TARGET_ARCH=amd64 or arm64}"
    case "$ARCH:$(uname -m)" in
        amd64:x86_64|arm64:aarch64) ;;
        *) echo "Native architecture mismatch: $ARCH on $(uname -m)" >&2; exit 2 ;;
    esac
    if [[ ! $version =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ || ! ${SOURCE_SHA256:-} =~ ^[0-9a-f]{64}$ ]]; then
        echo "Expected an exact $product version and its catalog SOURCE_SHA256" >&2
        exit 2
    fi
    OUT_DIR="${OUT_DIR:-$PWD/out}"
    mkdir -p "$OUT_DIR"
    OUT_DIR="$(cd "$OUT_DIR" && pwd -P)"
    jobs="${JOBS:-$(nproc)}"
    [[ $jobs =~ ^[1-9][0-9]?$ ]] || jobs=2
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/armilore-$product-XXXXXXXX")"
    trap 'rm -rf -- "${WORK:?}"' EXIT
    mkdir -p "$WORK/src" "$WORK/destdir"
    cd "$WORK/src"
}

fetch_source() {
    local url="$1" digest="$2" archive="${1##*/}"
    echo "Downloading $archive"
    if [[ -n ${ARMILORE_MIRROR:-} && $url == https://github.com/* ]]; then url="${ARMILORE_MIRROR%/}/$url"; fi
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 3 \
        --connect-timeout 15 --max-time 600 "$url" -o "$archive"
    printf '%s  %s\n' "$digest" "$archive" | sha256sum -c -
    tar --no-same-owner -xf "$archive"
}

# Use a commit, including any recorded submodule revisions, on both runner architectures.
fetch_module() {
    local repo="$1" commit="$2" folder="${1##*/}"
    git init -q "$folder"
    git -C "$folder" remote add origin "https://github.com/$repo.git"
    git -C "$folder" fetch --no-tags --depth=1 origin "$commit"
    git -C "$folder" checkout --detach "$commit"
    git -C "$folder" submodule update --init --recursive --depth 1
}
