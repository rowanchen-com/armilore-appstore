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
        if [[ $series == 8.0 ]]; then
            fetch_source "https://archives.boost.io/release/1.77.0/source/boost_1_77_0.tar.bz2" "fc9f85fc030e233142908241af7a846e60630aa7388de9a5fafb1f3a26840854"
            opts+=("-DWITH_BOOST=$WORK/src/boost_1_77_0")
        fi
        opts+=(-DWITH_ROUTER=OFF -DWITH_MYSQLX=OFF) ;;
    mariadb)
        fetch_source "https://archive.mariadb.org/mariadb-$VERSION/source/mariadb-$VERSION.tar.gz" "$SOURCE_SHA256"
        opts+=(-DWITH_ZLIB=system -DWITHOUT_TOKUDB=ON -DWITHOUT_ROCKSDB=ON -DWITH_WSREP=OFF -DWITH_PCRE=system) ;;
    percona)
        case "$VERSION" in
            8.4.13) revision=13 ;;
            *) echo "Missing Percona release revision" >&2; exit 2 ;;
        esac
        fetch_source "https://downloads.percona.com/downloads/Percona-Server-$series/Percona-Server-$VERSION-$revision/source/tarball/percona-server-$VERSION-$revision.tar.gz" "$SOURCE_SHA256"
        opts+=(-DWITH_ROUTER=OFF -DWITH_MYSQLX=OFF -DWITHOUT_ROCKSDB=ON) ;;
    *) exit 2 ;;
esac
case "$PRODUCT" in
    mysql) sources=(mysql-*/CMakeLists.txt) ;;
    mariadb) sources=(mariadb-*/CMakeLists.txt) ;;
    percona) sources=(*/CMakeLists.txt) ;;
esac
[[ ${#sources[@]} == 1 && -f ${sources[0]} ]]
# EL 9 ships zlib 1.2.11. MySQL 8.4 and its Percona fork need at least
# 1.2.13, included in their checksum-pinned source archives.
if [[ $PRODUCT == mysql || $PRODUCT == percona ]]; then
    opts+=(-DWITH_ZLIB=bundled)
fi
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
