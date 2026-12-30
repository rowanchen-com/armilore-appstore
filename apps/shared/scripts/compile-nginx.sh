#!/usr/bin/env bash
# Shared Nginx recipe for host compilation and release builds.
set -euo pipefail

OPENSSL_VERSION=3.5.10
PCRE2_VERSION=10.50
ZLIB_VERSION=1.4
SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd -P)"
source "$SCRIPT_DIR/compile-common.sh"
prepare_build nginx "$VERSION"
PREFIX="/opt/armilore/server/nginx"

fetch_source "https://nginx.org/download/nginx-${VERSION}.tar.gz" "$SOURCE_SHA256"
fetch_source "https://github.com/openssl/openssl/releases/download/openssl-${OPENSSL_VERSION}/openssl-${OPENSSL_VERSION}.tar.gz" \
    809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03
fetch_source "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-${PCRE2_VERSION}/pcre2-${PCRE2_VERSION}.tar.gz" \
    6b82c13aec938cc8187e31d067277160ebd2262524c3ecd2dbf392511d623e4d
fetch_source "https://github.com/madler/zlib/releases/download/v${ZLIB_VERSION}/zlib-${ZLIB_VERSION}.tar.gz" \
    02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584

fetch_module google/ngx_brotli 53e0fb55f250f48fe80c0ddbf6c0f7103cdbaae1
fetch_module tokers/zstd-nginx-module 057a7d339af1111d04b5a9ac5ae9b0250d17cd94
fetch_module openresty/headers-more-nginx-module c2a794f92bdc0130c9fe8671f67e8897b9bd3189

echo "=== Building Brotli static library ==="
mkdir -p ngx_brotli/deps/brotli/out
cmake -S ngx_brotli/deps/brotli -B ngx_brotli/deps/brotli/out \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
cmake --build ngx_brotli/deps/brotli/out --parallel "$jobs"
test -s ngx_brotli/deps/brotli/out/libbrotlienc.a
test -s ngx_brotli/deps/brotli/out/libbrotlicommon.a

extra=()
if [[ ,${BUILD_PROFILE:-}, == *,cache_purge,* ]]; then
    fetch_source "https://codeload.github.com/FRiCKLE/ngx_cache_purge/tar.gz/refs/tags/2.3" cb7d5f22919c613f1f03341a1aeb960965269302e9eb23425ccaabd2f5dcbbec
    extra+=("--add-module=$WORK/src/ngx_cache_purge-2.3")
fi
if [[ ,${BUILD_PROFILE:-}, == *,dav_ext,* ]]; then
    fetch_source "https://codeload.github.com/arut/nginx-dav-ext-module/tar.gz/refs/tags/v3.0.0" d2499d94d82d4e4eac8425d799e52883131ae86a956524040ff2fd230ef9f859
    extra+=("--add-module=$WORK/src/nginx-dav-ext-module-3.0.0")
fi
if [[ ,${BUILD_PROFILE:-}, == *,image_filter,* ]]; then
    extra+=(--with-http_image_filter_module)
fi
echo "=== Configuring & Compiling Nginx ${VERSION} (${ARCH}) ==="
cd "nginx-${VERSION}"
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
    "${extra[@]}" \
    --with-cc-opt="-O2 -fstack-protector-strong" \
    --with-ld-opt="-Wl,-z,relro,-z,now"

make -j"$jobs"
make DESTDIR="$WORK/destdir" install

STAGE="${WORK}/destdir${PREFIX}"
mkdir -p "$STAGE/lib"
strip --strip-unneeded "${STAGE}/sbin/nginx"
if [[ -n ${BUNDLE_LIBS:-} ]]; then bash "$BUNDLE_LIBS" "$STAGE"; fi

printf '%s\n' "$VERSION" > "${STAGE}/VERSION"
[[ "$("$STAGE/sbin/nginx" -v 2>&1)" == "nginx version: nginx/$VERSION" ]]
test -s "$STAGE/conf/mime.types"
test -s "$STAGE/conf/fastcgi_params"
build_info="$("$STAGE/sbin/nginx" -V 2>&1)"
printf '%s\n' "$build_info"
for flag in "${extra[@]}"; do
    [[ $build_info == *"$flag"* ]] || { echo "Missing Nginx module: $flag" >&2; exit 1; }
done
ldd "${STAGE}/sbin/nginx"

ARCHIVE="${OUT_DIR}/nginx-linux-${ARCH}.tar.gz"
tar -czf "$ARCHIVE" -C "$STAGE" sbin conf lib VERSION
printf '%s\n' "$VERSION" > "${OUT_DIR}/VERSION"
ls -lh "$ARCHIVE"
