#!/usr/bin/env bash
# Bundles non-glibc runtime shared libraries into <prefix>/lib and sets relocatable RPATH ($ORIGIN)
# so precompiled binaries run cleanly across Debian 11+, Ubuntu 20.04+, and Rocky/Alma 9+ without
# breaking on host package upgrades.
set -euo pipefail

STAGE_DIR="${1:?Usage: bundle-libs.sh <stage_dir>}"
LIB_DIR="${STAGE_DIR}/lib"
mkdir -p "$LIB_DIR"

is_core_system_lib() {
    local base="$1"
    case "$base" in
        linux-vdso.so*|linux-gate.so*|ld-linux*.so*|libc.so.*|libm.so.*|libdl.so.*|librt.so.*|\
        libpthread.so.*|libresolv.so.*|libnsl.so.*|libutil.so.*|libcrypt.so.*|libnss_*.so*|\
        libgcc_s.so.*|libstdc++.so.*)
            return 0 ;;
        *)
            return 1 ;;
    esac
}

collect_deps() {
    local target="$1"
    ldd "$target" 2>/dev/null | awk '/=> \//{print $3}' | while IFS= read -r src; do
        [[ -f $src ]] || continue
        local base real
        base="$(basename "$src")"
        if is_core_system_lib "$base"; then
            continue
        fi
        if [[ ! -f "${LIB_DIR}/${base}" ]]; then
            real="$(readlink -f "$src")"
            cp -L "$real" "${LIB_DIR}/${base}"
            chmod 755 "${LIB_DIR}/${base}"
        fi
    done
}

# Pass 1: collect direct deps of binaries and extension .so files
while IFS= read -r -d '' bin; do
    file "$bin" | grep -q 'ELF ' || continue
    collect_deps "$bin"
done < <(find "$STAGE_DIR" \( -path "${STAGE_DIR}/bin/*" -o -path "${STAGE_DIR}/sbin/*" -o -path "${STAGE_DIR}/modules/*" -o -path "${STAGE_DIR}/lib/php/extensions/*" \) -type f -print0)

# Pass 2-4: collect transitive deps of bundled shared libraries
for _ in 1 2 3; do
    shopt -s nullglob
    for so in "${LIB_DIR}"/*.so*; do
        [[ -f $so ]] || continue
        collect_deps "$so"
    done
done

# Patch RPATH on binaries -> $ORIGIN/../lib
for dir in "${STAGE_DIR}/bin" "${STAGE_DIR}/sbin"; do
    [[ -d $dir ]] || continue
    for bin in "$dir"/*; do
        [[ -f $bin ]] || continue
        file "$bin" | grep -q 'ELF ' || continue
        patchelf --force-rpath --set-rpath '$ORIGIN/../lib' "$bin"
    done
done

# Patch RPATH on bundled shared libraries -> $ORIGIN
shopt -s nullglob
for so in "${LIB_DIR}"/*.so*; do
    [[ -f $so ]] || continue
    file "$so" | grep -q 'ELF ' || continue
    patchelf --force-rpath --set-rpath '$ORIGIN' "$so"
done

# Patch RPATH on PHP dynamic extensions -> $ORIGIN/../../..
if [[ -d "${STAGE_DIR}/lib/php/extensions" ]]; then
    while IFS= read -r -d '' ext; do
        file "$ext" | grep -q 'ELF ' || continue
        patchelf --force-rpath --set-rpath '$ORIGIN/../../..' "$ext"
    done < <(find "${STAGE_DIR}/lib/php/extensions" -type f -name '*.so' -print0)
fi

echo "Bundled $(find "$LIB_DIR" -maxdepth 1 -type f -name '*.so*' | wc -l) shared libraries into ${LIB_DIR}"
