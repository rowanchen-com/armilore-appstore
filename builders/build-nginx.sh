#!/usr/bin/env bash
# Builds Armilore standalone enterprise Nginx inside a baseline glibc 2.31 (Debian 11) container:
# OpenSSL 3 + HTTP/3 QUIC + HTTP/2 + PCRE2 JIT + Brotli + Zstd + headers-more + RPATH lib isolation.
set -euo pipefail

NGINX_VERSION="${NGINX_VERSION:?Set NGINX_VERSION from the release matrix}"
OPENSSL_VERSION="${OPENSSL_VERSION:-3.4.1}"
PCRE2_VERSION="${PCRE2_VERSION:-10.44}"
ZLIB_VERSION="${ZLIB_VERSION:-1.3.1}"
ARCH="${TARGET_ARCH:?Set TARGET_ARCH=amd64 or arm64}"
OUT_DIR="${OUT_DIR:-$(pwd)/out}"
SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"

[[ $NGINX_VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
test -s "$SCRIPT_DIR/../apps/nginx/versions/$NGINX_VERSION/data.yml" || exit 2
PREFIX="/opt/armilore/server/nginx"
WORK="$(mktemp -d /tmp/build-nginx-XXXXXX)"
trap 'rm -rf -- "$WORK"' EXIT

mkdir -p "$OUT_DIR" "$WORK/src" "$WORK/destdir"
cd "$WORK/src"

echo "=== Downloading Nginx ${NGINX_VERSION} & enterprise modules ==="
curl -fsSL "https://nginx.org/download/nginx-${NGINX_VERSION}.tar.gz" | tar -xz
curl -fsSL "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz" | tar -xz
curl -fsSL "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-${PCRE2_VERSION}/pcre2-${PCRE2_VERSION}.tar.gz" | tar -xz
curl -fsSL "https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/zlib-${ZLIB_VERSION}.tar.gz" | tar -xz

git clone --depth 1 --recurse-submodules --shallow-submodules https://github.com/google/ngx_brotli.git
git clone --depth 1 https://github.com/tokers/zstd-nginx-module.git
git clone --depth 1 https://github.com/openresty/headers-more-nginx-module.git

echo "=== Building Brotli static library ==="
mkdir -p ngx_brotli/deps/brotli/out
cmake -S ngx_brotli/deps/brotli -B ngx_brotli/deps/brotli/out \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
cmake --build ngx_brotli/deps/brotli/out --target brotlienc brotlidec brotlicommon -j"$(nproc)"

echo "=== Configuring & Compiling Nginx ${NGINX_VERSION} (${ARCH}) ==="
cd "nginx-${NGINX_VERSION}"
./configure \
    --prefix="${PREFIX}" \
    --sbin-path="${PREFIX}/sbin/nginx" \
    --modules-path="${PREFIX}/modules" \
    --conf-path="${PREFIX}/conf/nginx.conf" \
    --error-log-path="${PREFIX}/logs/error.log" \
    --http-log-path="${PREFIX}/logs/access.log" \
    --pid-path="${PREFIX}/run/nginx.pid" \
    --lock-path="${PREFIX}/run/nginx.lock" \
    --http-client-body-temp-path="${PREFIX}/temp/client_body" \
    --http-proxy-temp-path="${PREFIX}/temp/proxy" \
    --http-fastcgi-temp-path="${PREFIX}/temp/fastcgi" \
    --http-uwsgi-temp-path="${PREFIX}/temp/uwsgi" \
    --http-scgi-temp-path="${PREFIX}/temp/scgi" \
    --user=www-data \
    --group=www-data \
    --with-threads \
    --with-file-aio \
    --with-compat \
    --with-http_ssl_module \
    --with-http_v2_module \
    --with-http_v3_module \
    --with-http_realip_module \
    --with-http_addition_module \
    --with-http_sub_module \
    --with-http_dav_module \
    --with-http_flv_module \
    --with-http_mp4_module \
    --with-http_gunzip_module \
    --with-http_gzip_static_module \
    --with-http_auth_request_module \
    --with-http_random_index_module \
    --with-http_secure_link_module \
    --with-http_slice_module \
    --with-http_stub_status_module \
    --with-stream \
    --with-stream_ssl_module \
    --with-stream_ssl_preread_module \
    --with-stream_realip_module \
    --with-openssl="${WORK}/src/openssl-${OPENSSL_VERSION}" \
    --with-openssl-opt="enable-ktls" \
    --with-pcre="${WORK}/src/pcre2-${PCRE2_VERSION}" \
    --with-pcre-jit \
    --with-zlib="${WORK}/src/zlib-${ZLIB_VERSION}" \
    --add-module="${WORK}/src/ngx_brotli" \
    --add-module="${WORK}/src/zstd-nginx-module" \
    --add-module="${WORK}/src/headers-more-nginx-module" \
    --with-cc-opt="-O2 -fstack-protector-strong" \
    --with-ld-opt="-Wl,-z,relro,-z,now"

make -j"$(nproc)"
make DESTDIR="$WORK/destdir" install

STAGE="${WORK}/destdir${PREFIX}"
strip --strip-unneeded "${STAGE}/sbin/nginx"
bash "${SCRIPT_DIR}/bundle-libs.sh" "$STAGE"

printf '%s\n' "$NGINX_VERSION" > "${STAGE}/VERSION"
"${STAGE}/sbin/nginx" -V
ldd "${STAGE}/sbin/nginx"

ARCHIVE="${OUT_DIR}/nginx-linux-${ARCH}.tar.gz"
tar -czf "$ARCHIVE" -C "$STAGE" sbin conf lib VERSION
printf '%s\n' "$NGINX_VERSION" > "${OUT_DIR}/VERSION"
ls -lh "$ARCHIVE"
