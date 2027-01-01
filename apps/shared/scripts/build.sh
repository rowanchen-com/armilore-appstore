#!/usr/bin/env bash
# Return a path relative to the catalog's apps/ directory for both build environments.
source_recipe() {
    case "$1" in
        mysql|mariadb|percona) echo shared/scripts/compile-sql.sh ;;
        postgresql|redis|valkey|memcached) echo shared/scripts/compile-service.sh ;;
        nginx) echo shared/scripts/compile-nginx.sh ;;
        php) echo shared/scripts/compile-php.sh ;;
        *) echo "No source recipe for $1" >&2; return 2 ;;
    esac
}

# Only install a toolchain after the operator has selected a source build.
build_deps() (
    local product="$1" family
    source /etc/os-release
    ID="${ID,,}"
    family="$(armilore_package_manager "$ID" "$VERSION_ID")" || {
        echo "Unsupported distribution: $ID $VERSION_ID" >&2
        exit 1
    }
    local -a apt=(build-essential ca-certificates curl git pkg-config xz-utils bzip2 perl)
    local -a rpm=(gcc gcc-c++ make ca-certificates git pkgconf-pkg-config xz bzip2 perl tar gzip findutils diffutils)
    command -v curl >/dev/null || rpm+=(curl)
    case "$product" in
        nginx)
            apt+=(cmake libzstd-dev)
            rpm+=(cmake libzstd-devel)
            if [[ ,${ARG_PROFILE:-}, == *,dav_ext,* ]]; then
                apt+=(libxml2-dev libxslt1-dev)
                rpm+=(libxml2-devel libxslt-devel)
            fi
            if [[ ,${ARG_PROFILE:-}, == *,image_filter,* ]]; then
                apt+=(libgd-dev)
                rpm+=(gd-devel)
            fi ;;
        php)
            apt+=(autoconf bison re2c libssl-dev libcurl4-openssl-dev libxml2-dev libsqlite3-dev
                libonig-dev libpng-dev libjpeg-dev libwebp-dev libfreetype6-dev libicu-dev
                libzip-dev libpq-dev libsodium-dev libxslt1-dev libbz2-dev libgmp-dev libreadline-dev zlib1g-dev)
            rpm+=(autoconf bison re2c openssl-devel libcurl-devel libxml2-devel sqlite-devel oniguruma-devel
                libpng-devel libjpeg-turbo-devel libwebp-devel freetype-devel libicu-devel libzip-devel
                libpq-devel libsodium-devel libxslt-devel bzip2-devel gmp-devel readline-devel 'pkgconfig(zlib)')
            if [[ ,${ARG_PROFILE:-}, == *,avif,* ]]; then apt+=(libavif-dev); rpm+=(libavif-devel); fi
            if [[ ,${ARG_PROFILE:-}, == *,systemd,* ]]; then apt+=(libsystemd-dev); rpm+=(systemd-devel); fi ;;
        php-extensions)
            apt+=(autoconf unzip)
            rpm+=(autoconf automake libtool unzip)
            local package
            local -a packages
            IFS=, read -ra packages <<< "$2"
            for package in "${packages[@]}"; do
                case "${package%%:*}" in
                    amqp/amqp)
                        apt+=(librabbitmq-dev)
                        rpm+=(librabbitmq-devel) ;;
                    imagick/imagick)
                        apt+=(libmagickwand-dev)
                        rpm+=(ImageMagick-devel) ;;
                    php-memcached/php-memcached)
                        apt+=(libmemcached-dev libsasl2-dev zlib1g-dev)
                        rpm+=(libmemcached-awesome-devel cyrus-sasl-devel 'pkgconfig(zlib)') ;;
                    pecl/yaml)
                        apt+=(libyaml-dev)
                        rpm+=(libyaml-devel) ;;
                    mongodb/mongodb-extension|swoole/swoole)
                        apt+=(libssl-dev zlib1g-dev)
                        rpm+=(openssl-devel 'pkgconfig(zlib)') ;;
                esac
            done ;;
        mysql|percona|mariadb)
            apt+=(cmake ninja-build bison libncurses-dev libssl-dev libaio-dev libtirpc-dev libudev-dev
                libldap-dev libsasl2-dev libkrb5-dev libreadline-dev libcurl4-openssl-dev libxml2-dev
                libpcre2-dev libnuma-dev zlib1g-dev liblz4-dev libzstd-dev libevent-dev libbz2-dev liblzma-dev libsystemd-dev rpcsvc-proto)
            rpm+=(cmake ninja-build bison ncurses-devel openssl-devel libaio-devel libtirpc-devel
                openldap-devel cyrus-sasl-devel krb5-devel readline-devel libcurl-devel
                libxml2-devel pcre2-devel numactl-devel 'pkgconfig(zlib)' lz4-devel libzstd-devel libevent-devel
                bzip2-devel xz-devel systemd-devel rpcgen rpcsvc-proto-devel) ;;
        postgresql)
            apt+=(meson ninja-build bison flex gettext libreadline-dev libssl-dev zlib1g-dev liblz4-dev libzstd-dev
                libicu-dev libcurl4-openssl-dev libsystemd-dev libxml2-dev libxslt1-dev liburing-dev)
            rpm+=(meson ninja-build bison flex gettext readline-devel openssl-devel 'pkgconfig(zlib)' lz4-devel libzstd-devel
                libicu-devel libcurl-devel systemd-devel libxml2-devel libxslt-devel liburing-devel) ;;
        redis|valkey) apt+=(libsystemd-dev libssl-dev); rpm+=(systemd-devel openssl-devel) ;;
        memcached) apt+=(libevent-dev libssl-dev libsasl2-dev); rpm+=(libevent-devel openssl-devel cyrus-sasl-devel) ;;
        *) exit 2 ;;
    esac
    # Serialize the host package managers across independent app tasks.
    mkdir -p "$ARMILORE_TMP_DIR"
    exec 8>"$ARMILORE_TMP_DIR/build-deps.lock"
    flock -w 600 8
    case "$family" in
        apt)
            export DEBIAN_FRONTEND=noninteractive
            apt-get -o Acquire::Retries=3 -o APT::Update::Error-Mode=any update -qq
            apt-get install -y --no-remove --no-install-recommends "${apt[@]}" ;;
        dnf)
            local -a repos=()
            local extra=epel-release
            if [[ $ID == opencloudos ]]; then
                extra=epol-release
            else
                repos+=(--enablerepo=crb)
            fi
            # PHP needs re2c and libsodium. Optional extensions also use the extra repository.
            if [[ $product == php || $product == php-extensions ]]; then
                rpm -q "$extra" >/dev/null || dnf install -y "$extra"
            fi
            dnf install -y "${repos[@]}" "${rpm[@]}" ;;
    esac
)

# Compile outside the live installation under a dedicated unprivileged systemd identity.
# The root-owned recipes are copied from the same pinned catalog snapshot as run.sh.
host_compile() (
    local product="$1" version="$2" dest="$3" arch="$4" recipe prefix="$1"
    local jobs=1 free available required=2048 scratch unit per_job=900 min_ram=2048
    [[ ${ARMILORE_SOURCE_SHA256:-} =~ ^[0-9a-f]{64}$ ]] || { echo "Missing pinned source digest. Update the panel and catalog." >&2; exit 2; }
    recipe="../$(source_recipe "$product")" || exit 2
    available="$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo)"
    case "${recipe##*/}" in
        compile-sql.sh)
            required=20480
            # Admit small hosts with one worker, keep the conservative parallelism budget.
            per_job=2800
            if (( available < min_ram )); then
                echo "Insufficient available RAM for SQL compilation (need at least $min_ram MiB, available $available MiB). Select a prebuilt package." >&2
                exit 1
            fi
            ;;
        compile-php.sh) required=4096 ;;
    esac
    [[ $product == nginx ]] || prefix="$product-$version"
    free="$(df -Pk /var/tmp | awk 'NR==2 {print int($4/1024)}')"
    (( free >= required )) || { echo "Need at least $required MiB free in /var/tmp (available $free MiB)" >&2; exit 1; }
    jobs=$((available / per_job))
    (( jobs > 0 )) || jobs=1
    (( jobs <= 8 )) || jobs=8
    (( jobs <= $(nproc) )) || jobs="$(nproc)"
    echo "[build] $product $version, $jobs parallel jobs"
    build_deps "$product" </dev/null
    scratch="$(mktemp -d /var/tmp/armilore-build-XXXXXXXX)"
    unit="armilore-build-${scratch##*-}"
    trap 'systemctl stop "$unit.service" >/dev/null 2>&1 || true; rm -rf -- "${scratch:?}"' EXIT
    trap 'exit 143' INT TERM
    install -m 0644 ../shared/scripts/compile-common.sh "$recipe" "$scratch/"
    if ! id armilore-build >/dev/null 2>&1; then
        useradd --system --no-create-home --shell /usr/sbin/nologin armilore-build || id armilore-build >/dev/null
    fi
    [[ $(id -u armilore-build) != 0 ]]
    chmod 711 "$scratch"
    install -d -o armilore-build -m 0700 "$scratch/work"
    systemd-run --quiet --wait --pipe --collect --unit="$unit" \
        -p User=armilore-build -p NoNewPrivileges=yes -p PrivateTmp=no -p ProtectSystem=strict \
        -p "ReadWritePaths=$scratch/work" -p "WorkingDirectory=$scratch/work" \
        -p RuntimeMaxSec=20000 -p KillMode=control-group \
        /usr/bin/env "TMPDIR=$scratch/work" "HOME=$scratch/work" \
        "SOURCE_SHA256=$ARMILORE_SOURCE_SHA256" "TARGET_ARCH=$arch" "PRODUCT=$product" \
        "VERSION=$version" "JOBS=$jobs" \
        "PG_MODULES=${ARG_EXTENSIONS:-}" "BUILD_PROFILE=${ARG_PROFILE:-}" "ARMILORE_MIRROR=${ARMILORE_MIRROR:-}" \
        /bin/bash "$scratch/${recipe##*/}" </dev/null
    local built="$scratch/work/out/$prefix-linux-$arch.tar.gz"
    [[ -f $built && -s $built && ! -L $built && $(realpath -e "$built") == "$built" ]]
    cp -- "$built" "$dest"
)

validate_modules() {
    [[ -n ${ARG_PROFILE:-} ]] || return 0
    local module
    local -a selected
    IFS=, read -ra selected <<< "$ARG_PROFILE"
    for module in "${selected[@]}"; do
        [[ -n $module && ,$1, == *",$module,"* ]] || { echo "Unknown build module: $module" >&2; return 2; }
    done
    echo "[build] Selected modules: $ARG_PROFILE"
}

runtime_archive() {
    local product="$1" version="$2" arch="$3" tag="$4" dest="$5" name="$1-$2-linux-$3.tar.gz"
    if [[ $product == nginx ]]; then name="nginx-linux-$arch.tar.gz"; fi
    case "${ARG_BUILD:-source}" in
        source) host_compile "$product" "$version" "$dest" "$arch" ;;
        prebuilt)
            [[ -z ${ARG_PROFILE:-} ]] || { echo "Extended modules require a source build" >&2; return 2; }
            armilore_fetch_verified "$tag" "$name" "$dest" ;;
        *) return 2 ;;
    esac
}
