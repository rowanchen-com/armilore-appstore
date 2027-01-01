#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/compile-common.sh"
prepare_build "$PRODUCT" "$VERSION"
prefix="/opt/armilore/server/$PRODUCT"
stage="$WORK/destdir$prefix"
series="${VERSION%.*}"
opts=(-DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" -DINSTALL_LAYOUT=STANDALONE
    -DWITH_UNIT_TESTS=OFF -DWITH_SSL=system -DINSTALL_LIBDIR=lib
    -DINSTALL_BINDIR=bin -DINSTALL_SBINDIR=bin -DINSTALL_SCRIPTDIR=scripts)
case "$PRODUCT" in
    mysql)
        fetch_source "https://cdn.mysql.com/Downloads/MySQL-$series/mysql-$VERSION.tar.gz" "$SOURCE_SHA256"
        # MySQL 8.4 requires a newer zlib than EL 9 provides.
        opts+=(-DWITH_ROUTER=OFF -DWITH_MYSQLX=OFF -DWITH_ZLIB=bundled) ;;
    mariadb)
        fetch_source "https://archive.mariadb.org/mariadb-$VERSION/source/mariadb-$VERSION.tar.gz" "$SOURCE_SHA256"
        opts+=(-DWITH_ZLIB=system -DWITHOUT_TOKUDB=ON -DWITHOUT_ROCKSDB=ON -DWITH_WSREP=OFF -DWITH_PCRE=system) ;;
    *) exit 2 ;;
esac
sources=("$PRODUCT"-*/CMakeLists.txt)
[[ ${#sources[@]} == 1 && -f ${sources[0]} ]]
# Use the compilers installed by build_deps. Otherwise MySQL probes a separate
# /opt/rh toolset on EL 9 before checking the actual compiler versions.
opts+=("-DCMAKE_C_COMPILER=${CC:-gcc}" "-DCMAKE_CXX_COMPILER=${CXX:-g++}")
cmake -G Ninja -S "${sources[0]%/*}" -B "$WORK/build" "${opts[@]}"
cmake --build "$WORK/build" --parallel "$jobs"
# Let CMake strip installed binary targets, leaving scripts and symlinks intact.
DESTDIR="$WORK/destdir" cmake --install "$WORK/build" --strip
daemon=mysqld
parts=(bin lib share VERSION)
if [[ $PRODUCT == mariadb ]]; then
    daemon=mariadbd
    [[ -x $stage/scripts/mariadb-install-db ]]
    parts+=(scripts)
fi
if [[ -n ${BUNDLE_LIBS:-} ]]; then
    bash "$BUNDLE_LIBS" "$stage"
fi
# Verify the staged daemon and clients without build-host loader overrides.
unset LD_LIBRARY_PATH LD_PRELOAD
for exe in "$daemon" mysql mysqldump; do
    "$stage/bin/$exe" --no-defaults --version
done
"$stage/bin/$daemon" --no-defaults --version | grep -F "$VERSION"
printf '%s\n' "$VERSION" | tee "$OUT_DIR/VERSION" > "$stage/VERSION"
tar -czf "$OUT_DIR/$PRODUCT-$VERSION-linux-$ARCH.tar.gz" -C "$stage" "${parts[@]}"
