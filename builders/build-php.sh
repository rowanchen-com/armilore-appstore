#!/usr/bin/env bash
# Builds relocatable standalone PHP inside a baseline glibc 2.31 (Debian 11)
# container with full phpize/php-config/include headers for PHP Foundation PIE extension installation
# and RPATH=$ORIGIN/../lib shared library isolation.
set -euo pipefail

SERIES="${PHP_SERIES:?Set PHP_SERIES to a declared series}"
ARCH="${TARGET_ARCH:?Set TARGET_ARCH=amd64 or arm64}"
OUT_DIR="${OUT_DIR:-$(pwd)/out}"
SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"

[[ $SERIES =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo 'Invalid PHP version' >&2; exit 2; }
test -s "$SCRIPT_DIR/../apps/php/versions/$SERIES/data.yml" || { echo 'Undeclared PHP version' >&2; exit 2; }
PREFIX="/opt/armilore/server/php/${SERIES}"
WORK="$(mktemp -d /tmp/build-php-XXXXXX)"
trap 'rm -rf -- "$WORK"' EXIT

mkdir -p "$OUT_DIR" "$WORK/src" "$WORK/destdir"
cd "$WORK/src"

echo "=== Resolving PHP ${SERIES} source release ==="
FULL_VER=""
SRC_URL=""
if [[ -n ${PHP_VERSION_OVERRIDE:-} ]]; then
    FULL_VER="$PHP_VERSION_OVERRIDE"
    [[ $FULL_VER =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
    SRC_URL="https://www.php.net/distributions/php-${FULL_VER}.tar.xz"
elif [[ $SERIES =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    FULL_VER="$SERIES"
    SRC_URL="https://www.php.net/distributions/php-${FULL_VER}.tar.xz"
else
    RELEASE_JSON="$(curl -fsSL "https://www.php.net/releases/index.php?json&version=${SERIES}" 2>/dev/null || true)"
    FULL_VER="$(printf '%s' "$RELEASE_JSON" | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin)
    v=d.get("version","")
    print(v if isinstance(v,str) else "")
except Exception:
    print("")')"
    if [[ $FULL_VER =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $FULL_VER == "$SERIES."* ]]; then
        SRC_URL="https://www.php.net/distributions/php-${FULL_VER}.tar.xz"
    fi
fi

if [[ -n $SRC_URL ]]; then
    echo "Downloading official release tarball: ${SRC_URL}"
    curl -fsSL "$SRC_URL" -o php.tar.xz
    tar -xf php.tar.xz
    SRC_DIR="${WORK}/src/php-${FULL_VER}"
else
    # A matching upstream tag or series branch is required.
    echo "No GA release on php.net yet for ${SERIES}; resolving latest php/php-src tag or branch..."
    TAG="$(curl -fsSL "https://api.github.com/repos/php/php-src/tags?per_page=100" | python3 -c "import json,sys
s='${SERIES}'
tags=[t['name'] for t in json.load(sys.stdin) if t['name'].startswith(f'php-{s}.')]
print(tags[0] if tags else '')")"
    if [[ -n $TAG ]]; then
        FULL_VER="${TAG#php-}"
        echo "Cloning tag ${TAG} from php/php-src"
        git clone --depth 1 --branch "$TAG" https://github.com/php/php-src.git php-src
    else
        BRANCH="PHP-${SERIES}"
        if git ls-remote --heads https://github.com/php/php-src.git "$BRANCH" | grep -q "$BRANCH"; then
            FULL_VER="${SERIES}.0-dev"
            git clone --depth 1 --branch "$BRANCH" https://github.com/php/php-src.git php-src
        else
            echo "No matching upstream release, tag or branch for PHP $SERIES" >&2
            exit 1
        fi
    fi
    SRC_DIR="${WORK}/src/php-src"
    (cd "$SRC_DIR" && ./buildconf --force)
fi

echo "=== Configuring & Compiling PHP ${FULL_VER} (${ARCH}) -> ${PREFIX} ==="
cd "$SRC_DIR"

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
    --with-mysqli=mysqlnd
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

# Enable the configure switch only on releases that expose it.
if ./configure --help | grep -- '--enable-opcache' >/dev/null; then
    CONFIGURE_FLAGS+=(--enable-opcache)
fi

CFLAGS="-O2 -fstack-protector-strong" \
CXXFLAGS="-O2 -fstack-protector-strong" \
./configure "${CONFIGURE_FLAGS[@]}"

make -j"$(nproc)"
make INSTALL_ROOT="$WORK/destdir" install

STAGE="${WORK}/destdir${PREFIX}"
mkdir -p "${STAGE}/etc/conf.d" "${STAGE}/etc/php-fpm.d" "${STAGE}/logs" "${STAGE}/run"
cp -f php.ini-production "${STAGE}/etc/php.ini-production"
cp -f php.ini-development "${STAGE}/etc/php.ini-development"

# Strip debug symbols to keep bundle compact while retaining full include/ and phpize/php-config for PIE
strip --strip-unneeded "${STAGE}/bin/php" "${STAGE}/sbin/php-fpm" 2>/dev/null || true
find "${STAGE}/lib/php/extensions" -type f -name '*.so' -exec strip --strip-unneeded {} + 2>/dev/null || true

bash "${SCRIPT_DIR}/bundle-libs.sh" "$STAGE"
printf '%s\n' "$FULL_VER" > "${STAGE}/VERSION"

echo "=== Verifying standalone PHP ${FULL_VER} ==="
actual_full="$("$STAGE/bin/php" -n -r 'echo PHP_VERSION;')"
actual_minor="$("$STAGE/bin/php" -n -r 'echo PHP_MAJOR_VERSION, ".", PHP_MINOR_VERSION;')"
if [[ $SERIES =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    [[ $actual_full == "$SERIES" ]] || { echo "Expected PHP $SERIES, built $actual_full" >&2; exit 1; }
else
    [[ $actual_minor == "$SERIES" ]] || { echo "Expected PHP $SERIES, built $actual_minor" >&2; exit 1; }
fi
"$STAGE/bin/php" -n -v
"${STAGE}/bin/php" -n -m
"${STAGE}/sbin/php-fpm" -n -v
ldd "${STAGE}/bin/php"

ARCHIVE="${OUT_DIR}/php-${SERIES}-linux-${ARCH}.tar.gz"
tar -czf "$ARCHIVE" -C "$STAGE" bin sbin lib include etc VERSION
printf '%s\n' "$FULL_VER" > "${OUT_DIR}/VERSION"
ls -lh "$ARCHIVE"
