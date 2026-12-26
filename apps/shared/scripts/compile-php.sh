#!/usr/bin/env bash
# Builds relocatable standalone PHP inside a baseline glibc 2.31 (Debian 11)
# container with full phpize/php-config/include headers for PHP Foundation PIE extension installation
# and RPATH=$ORIGIN/../lib shared library isolation.
set -euo pipefail

SERIES="${PHP_SERIES:?Set PHP_SERIES to a declared version}"
SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
source "$SCRIPT_DIR/compile-common.sh"
prepare_build php "$SERIES"
PREFIX="/opt/armilore/server/php/${SERIES}"

fetch_source "https://www.php.net/distributions/php-${SERIES}.tar.xz" "$SOURCE_SHA256"
cd "php-$SERIES"

echo "=== Configuring PHP $SERIES ($ARCH) ==="
CONFIGURE_FLAGS=(
    --prefix="${PREFIX}"
    --with-config-file-path="${PREFIX}/etc"
    --with-config-file-scan-dir="${PREFIX}/etc/conf.d"
    --disable-cgi
    --enable-fpm
    --with-fpm-user=www-data
    --with-fpm-group=www-data
    --enable-bcmath
    --enable-calendar
    --enable-exif
    --enable-ftp
    --enable-gd
    --with-jpeg
    --with-webp
    --with-freetype
    --enable-intl
    --enable-mbstring
    --enable-pcntl
    --enable-soap
    --enable-sockets
    --enable-shmop
    --enable-sysvmsg
    --enable-sysvsem
    --enable-sysvshm
    --with-curl
    --with-openssl
    --with-pdo-mysql=mysqlnd
    --with-mysqli
    --with-pdo-pgsql
    --with-pgsql
    --with-pdo-sqlite
    --with-sqlite3
    --with-readline
    --with-sodium
    --with-xsl
    --with-zip
    --with-zlib
    --with-bz2
    --with-gmp
    --with-gettext
    --with-iconv
    --without-pear
)

if [[ ${BUILD_PROFILE:-standard} == extended ]]; then
    CONFIGURE_FLAGS+=(--with-fpm-systemd --with-avif --enable-litespeed)
fi

if ./configure --help | grep -- '--enable-opcache' >/dev/null; then
    CONFIGURE_FLAGS+=(--enable-opcache)
fi

CFLAGS="-O2 -fstack-protector-strong" \
CXXFLAGS="-O2 -fstack-protector-strong" \
./configure "${CONFIGURE_FLAGS[@]}"

make -j"$jobs"
make INSTALL_ROOT="$WORK/destdir" install

STAGE="${WORK}/destdir${PREFIX}"
mkdir -p "${STAGE}/etc/conf.d" "${STAGE}/etc/php-fpm.d" "${STAGE}/logs" "${STAGE}/run"
cp -f php.ini-production "${STAGE}/etc/php.ini-production"
cp -f php.ini-development "${STAGE}/etc/php.ini-development"

# Preserve the extension ABI directory even if all bundled modules are static.
test -x "$STAGE/bin/phpize"
test -x "$STAGE/bin/php-config"
test -d "$STAGE/include/php"
test -d "$STAGE/lib/php/build"
ext_dir="$("$STAGE/bin/php-config" --extension-dir)"
[[ $ext_dir == "$PREFIX/lib/php/extensions/"* ]]
mkdir -p "$WORK/destdir$ext_dir"
strip --strip-unneeded "$STAGE/bin/php" "$STAGE/sbin/php-fpm"
find "$STAGE/lib/php/extensions" -type f -name '*.so' -exec strip --strip-unneeded {} +

if [[ -n ${BUNDLE_LIBS:-} ]]; then bash "$BUNDLE_LIBS" "$STAGE"; fi
actual="$("$STAGE/bin/php" -n -r 'echo PHP_VERSION;')"
[[ $actual == "$SERIES" ]] || { echo "Expected PHP $SERIES, built $actual" >&2; exit 1; }
[[ $("$STAGE/sbin/php-fpm" -n -v) == "PHP $SERIES "* ]]
"$STAGE/bin/php" -n -r '
    foreach (["curl", "gd", "intl", "mbstring", "openssl", "pdo_mysql", "pdo_pgsql", "sodium", "zip"] as $name) {
        if (!extension_loaded($name)) {
            fwrite(STDERR, "Missing extension: $name\n");
            exit(1);
        }
    }
'
printf '%s\n' "$actual" > "$STAGE/VERSION"

ARCHIVE="${OUT_DIR}/php-${SERIES}-linux-${ARCH}.tar.gz"
tar -czf "$ARCHIVE" -C "$STAGE" bin sbin lib include etc VERSION
cp "$STAGE/VERSION" "$OUT_DIR/VERSION"
ls -lh "$ARCHIVE"
