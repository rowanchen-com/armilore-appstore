#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/compile-common.sh"
# PostgreSQL release numbers use major.minor since 10.
prepare_build "$PRODUCT" "$VERSION"
prefix="/opt/armilore/server/$PRODUCT/runtime"
stage="$WORK/destdir$prefix"

build_pg_modules() {
    local module key url hash dir
    local -a modules
    IFS=, read -ra modules <<< "${PG_MODULES:-}"
    export PATH="$stage/bin:$PATH" LD_LIBRARY_PATH="$stage/lib" PG_CONFIG="$stage/bin/pg_config"
    for module in "${modules[@]}"; do
        key="$module"
        if [[ $module == pgaudit ]]; then key="pgaudit:${VERSION%%.*}"; fi
        case "$key" in
            vector) url="https://codeload.github.com/pgvector/pgvector/tar.gz/refs/tags/v0.8.2"; hash=69f4019389af05dc1c9548deb8628e62878e6e207c03907f2b8af2016472cdaa ;;
            pg_cron) url="https://codeload.github.com/citusdata/pg_cron/tar.gz/refs/tags/v1.6.7"; hash=d950bc29155f31017567e23a31d268ff672e98276c0e9d062512fb7870351f03 ;;
            pg_repack) url="https://codeload.github.com/reorg/pg_repack/tar.gz/refs/tags/ver_1.5.3"; hash=9439892c0b7c7575677f61133e5692f3e8cfd5c6688c5db4fb202320c668c745 ;;
            pg_partman) url="https://codeload.github.com/pgpartman/pg_partman/tar.gz/refs/tags/v5.4.3"; hash=c52e3b8cf80d306468f48fbdb1905e4c2574bf8362240af57aebbbf9e18c6fe2 ;;
            hypopg) url="https://codeload.github.com/HypoPG/hypopg/tar.gz/refs/tags/1.4.2"; hash=30596ca3d71b33af53326cdf27ed9fc794dc6db33864c531fde1e48c1bf7de7d ;;
            orafce) url="https://codeload.github.com/orafce/orafce/tar.gz/refs/tags/VERSION_4_16_0"; hash=cee32bf74063e17219c7ac8cbe855c849fb3d7cff7591449aa22d06cbeaef854 ;;
            pg_ivm) url="https://codeload.github.com/sraoss/pg_ivm/tar.gz/refs/tags/v1.13"; hash=0868e5f6473d5de70e5314decd221ce4e7d2e1326ee99384fd593a0866bca1ab ;;
            pgaudit:18) url="https://codeload.github.com/pgaudit/pgaudit/tar.gz/refs/tags/18.0"; hash=988e8afeda320ebe0a3e632ef6b6bce5d3a08346c2e100a173a585c9521d1fa5 ;;
            pgaudit:19) url="https://codeload.github.com/pgaudit/pgaudit/tar.gz/refs/tags/19.0"; hash=92a54b2c0b62d60f6dfc91fa5e99ca5b74dac327d5e4fee4b100624e9caff9bd ;;
            http) url="https://codeload.github.com/pramsey/pgsql-http/tar.gz/refs/tags/v1.7.0"; hash=d0330cbf32b37be3bd7ce52919439c903a6f4e88e99e359de2db4050bc3ef726 ;;
            *) echo "Unknown PostgreSQL extension $module" >&2; exit 2 ;;
        esac
        dir="$WORK/src/ext-$module"
        mkdir "$dir"
        (
            cd "$dir"
            fetch_source "$url" "$hash"
            cd -- */
            make -j"$jobs" USE_PGXS=1 PG_CONFIG="$PG_CONFIG"
            make USE_PGXS=1 PG_CONFIG="$PG_CONFIG" install
        )
        [[ -f $("$PG_CONFIG" --sharedir)/extension/$module.control ]] || exit 1
    done
}

case "$PRODUCT" in
    postgresql)
        fetch_source "https://ftp.postgresql.org/pub/source/v$VERSION/postgresql-$VERSION.tar.bz2" "$SOURCE_SHA256"
        cd "postgresql-$VERSION"
        meson setup build --buildtype=release --prefix="$prefix" --libdir=lib \
            -Dnls=enabled -Dlz4=enabled -Dzstd=enabled -Dssl=openssl -Dsystemd=enabled \
            -Dliburing=auto -Dlibxml=enabled -Dlibxslt=enabled -Dicu=enabled
        ninja -C build -j "$jobs"
        DESTDIR="$WORK/destdir" ninja -C build install
        "$stage/bin/postgres" --version | grep -F "PostgreSQL) $VERSION"
        build_pg_modules ;;
    redis|valkey)
        if [[ $PRODUCT == redis ]]; then
            url="https://download.redis.io/releases/redis-$VERSION.tar.gz"
        else
            url="https://codeload.github.com/valkey-io/valkey/tar.gz/refs/tags/$VERSION"
        fi
        fetch_source "$url" "$SOURCE_SHA256"
        cd "$PRODUCT-$VERSION"
        make -j"$jobs" BUILD_TLS=yes USE_SYSTEMD=yes
        make BUILD_TLS=yes USE_SYSTEMD=yes PREFIX="$stage" install
        "$stage/bin/$PRODUCT-server" --version | grep -F "$VERSION"
        test -x "$stage/bin/$PRODUCT-cli" ;;
    memcached)
        fetch_source "https://memcached.org/files/memcached-$VERSION.tar.gz" "$SOURCE_SHA256"
        cd "memcached-$VERSION"
        ./configure --prefix="$prefix" --enable-tls --enable-sasl --enable-sasl-pwdb
        make -j"$jobs"
        make DESTDIR="$WORK/destdir" install
        "$stage/bin/memcached" -h | grep -F "memcached $VERSION" ;;
    *) exit 2 ;;
esac
printf '%s\n' "$VERSION" > "$stage/VERSION"
tar -czf "$OUT_DIR/$PRODUCT-$VERSION-linux-$ARCH.tar.gz" -C "$stage" .
