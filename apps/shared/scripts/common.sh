#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 022

# Unified Armilore root (defaults to /opt/armilore):
#   panel/   server/   docker/   sites/   backup/
ARMILORE_ROOT="${ARMILORE_ROOT:-/opt/armilore}"
ARMILORE_PACKAGES_REPO="${ARMILORE_PACKAGES_REPO:-rowanchen-com/armilore-packages}"
ARMILORE_MIRROR="${ARMILORE_MIRROR:-}"

ARMILORE_PANEL_DIR="${ARMILORE_ROOT}/panel"
ARMILORE_CONF_DIR="${ARMILORE_PANEL_DIR}/conf"
ARMILORE_DATA_DIR="${ARMILORE_PANEL_DIR}/data"
ARMILORE_STORE_DIR="${ARMILORE_PANEL_DIR}/appstore"
ARMILORE_TOOLS_DIR="${ARMILORE_PANEL_DIR}/tools"
ARMILORE_LOGS_DIR="${ARMILORE_PANEL_DIR}/logs"

ARMILORE_SERVER_DIR="${ARMILORE_ROOT}/server"
ARMILORE_DOCKER_DIR="${ARMILORE_ROOT}/docker"
ARMILORE_DOCKER_APPS_DIR="${ARMILORE_DOCKER_DIR}/apps"
ARMILORE_SITES_DIR="${ARMILORE_ROOT}/sites"
ARMILORE_BACKUP_DIR="${ARMILORE_ROOT}/backup"
ARMILORE_TMP_DIR="${ARMILORE_PANEL_DIR}/tmp"

# Called from the application directory. A release can replace a whole default file.
install_default() {
    local name="$1" version="$2" dest="$3" src
    [[ $name =~ ^[a-z][a-z0-9-]*\.(ini|conf|toml|json|yml)$ &&
       $name != sources.ini && $name != docker-compose.yml && $name != data.yml &&
       $version =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || return 2
    [[ -f "versions/$version/data.yml" ]] || return 2
    if [[ -e $dest || -L $dest ]]; then
        [[ -f $dest && ! -L $dest ]] || return 1
        return 0
    fi
    src="versions/$version/$name"
    if [[ ! -e $src && ! -L $src ]]; then
        src="defaults/$name"
    fi
    [[ -f $src && -s $src && ! -L $src ]] || {
        printf 'Missing or invalid configuration file %s\n' "$src" >&2
        return 1
    }
    cp -nT -- "$src" "$dest"
}

backup_dir="${ARMILORE_BACKUP_DIR}"
prepare_backup() {
    umask 077
    mkdir -p "$backup_dir"
    stamp=$(date -u +%Y%m%d-%H%M%S-%N)
}

armilore_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        *) echo "Unsupported CPU architecture: $(uname -m)" >&2; exit 1 ;;
    esac
}

# Detects the host's modern Linux package-manager family (`apt` or `dnf`).
# Explicitly rejects EOL CentOS.
armilore_pkg_family() {
    local os_id=""
    if [[ -r /etc/os-release ]]; then
        os_id="$(awk -F= '$1=="ID"{gsub(/"|\x27/,"",$2); print tolower($2); exit}' /etc/os-release)"
    fi
    if [[ "$os_id" == "centos" ]]; then
        echo "unsupported"
        return 0
    fi
    if command -v dpkg-query >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1; then
        echo "apt"
    elif command -v rpm >/dev/null 2>&1 && command -v dnf >/dev/null 2>&1; then
        echo "dnf"
    else
        echo "unsupported"
    fi
}

armilore_download_url() {
    local tag="$1" file="$2"
    if [[ ! $ARMILORE_PACKAGES_REPO =~ ^[a-zA-Z0-9][a-zA-Z0-9-]*/[a-zA-Z0-9_][a-zA-Z0-9_.-]*$ ||
          ! $tag =~ ^pkg-[a-zA-Z0-9_.-]{1,124}$ || $tag == *..* || $tag == *. || $tag == *.lock ||
          ! $file =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ || $file == *..* ]]; then
        echo "Invalid package repository, release tag or asset name" >&2
        return 2
    fi
    armilore_raw_url "https://github.com/${ARMILORE_PACKAGES_REPO}/releases/download/${tag}/${file}"
}

armilore_raw_url() {
    local origin="$1"
    if [[ -n $ARMILORE_MIRROR ]]; then
        printf '%s/%s\n' "${ARMILORE_MIRROR%/}" "$origin"
    else
        printf '%s\n' "$origin"
    fi
}

# Only a single, exact SHA256SUMS entry may authorize the requested archive.
armilore_fetch_verified() (
    local tag="$1" file="$2" dest="$3"
    local work sums_url file_url expected
    local -a fetch=(curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 15 --retry-max-time 480)
    sums_url="$(armilore_download_url "$tag" SHA256SUMS.txt)" || exit 2
    file_url="$(armilore_download_url "$tag" "$file")" || exit 2
    work="$(mktemp -d "${ARMILORE_TMP_DIR}/dl-XXXXXX")" || exit 1
    trap 'rm -rf -- "${work:?}"' EXIT

    echo "Fetching ${ARMILORE_PACKAGES_REPO} release $tag"
    if ! "${fetch[@]}" --max-time 45 --max-filesize 65536 "$sums_url" -o "$work/SHA256SUMS.txt"; then
        echo "Could not fetch $tag/SHA256SUMS.txt. Check the network, mirror and published release in ${ARMILORE_PACKAGES_REPO}." >&2
        exit 1
    fi
    if ! expected="$(awk -v f="$file" '
        { sub(/\r$/, "") }
        $2 == f || $2 == ("*" f) {
            matches++
            if (NF != 2 || length($1) != 64 || $1 !~ /^[a-fA-F0-9]+$/) exit 1
            print $1
        }
        END { if (matches != 1) exit 1 }
    ' "$work/SHA256SUMS.txt")"; then
        echo "Missing, duplicate or malformed checksum for $file in $tag/SHA256SUMS.txt" >&2
        exit 1
    fi

    echo "Downloading $file"
    if ! "${fetch[@]}" --max-time 600 "$file_url" -o "$work/$file"; then
        echo "Cannot download $tag/$file from ${ARMILORE_PACKAGES_REPO}" >&2
        exit 1
    fi
    (cd "$work" && printf '%s  %s\n' "$expected" "$file" | sha256sum -c -) || exit 1
    mv -f -- "$work/$file" "$dest"
)

armilore_ensure_web_user() {
    if ! getent group www-data >/dev/null 2>&1; then
        groupadd --system www-data
    fi
    if ! id -u www-data >/dev/null 2>&1; then
        useradd --system --gid www-data --no-create-home --shell /usr/sbin/nologin www-data 2>/dev/null || \
            useradd --system --gid www-data --no-create-home --shell /sbin/nologin www-data
    fi
}

armilore_symlink() {
    local target="$1" link="$2"
    mkdir -p "$(dirname "$link")"
    ln -sfn "$target" "$link"
}

# Installs or updates official PHP Installer for Extensions (PIE: https://github.com/php/pie)
# strictly inside ${ARMILORE_ROOT}/panel/tools/pie (zero /usr/local pollution).
armilore_ensure_pie() (
    local pie_bin="${ARMILORE_TOOLS_DIR}/pie"
    mkdir -p "$ARMILORE_TOOLS_DIR" "$ARMILORE_TMP_DIR"
    if [[ -x $pie_bin && ${FORCE_PIE_UPDATE:-0} != 1 ]]; then
        return 0
    fi
    local pie_url tmp_pie
    pie_url="$(armilore_raw_url "https://github.com/php/pie/releases/latest/download/pie.phar")"
    tmp_pie="$(mktemp "${ARMILORE_TMP_DIR}/pie-XXXXXX.phar")"
    trap 'rm -f -- "$tmp_pie"' EXIT
    echo "Installing official PHP PIE extension manager -> $pie_bin"
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 --connect-timeout 20 --max-time 120 "$pie_url" -o "$tmp_pie"
    chmod 755 "$tmp_pie"
    mv -f "$tmp_pie" "$pie_bin"
)

# Ensures minimal build toolchain for PIE when compiling source-only Packagist extensions.
armilore_ensure_build_tools() {
    if command -v gcc >/dev/null 2>&1 && command -v make >/dev/null 2>&1 && command -v autoconf >/dev/null 2>&1; then
        return 0
    fi
    echo "Installing minimal C build tools (gcc/make/autoconf) for PIE extension compilation..."
    case "$(armilore_pkg_family)" in
        apt)
            apt-get update
            DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends build-essential autoconf pkg-config git unzip
            ;;
        dnf)
            dnf install -y gcc gcc-c++ make autoconf automake libtool pkgconf-pkg-config git unzip
            ;;
        *)
            echo "Please install gcc, make, and autoconf on a supported apt/dnf Linux distribution." >&2
            exit 1
            ;;
    esac
}

newer_version() {
    [[ $1 =~ ^[0-9]+(\.[0-9]+)*$ && $2 =~ ^[0-9]+(\.[0-9]+)*$ && $1 != "$2" ]] &&
        [[ $(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1) == "$2" ]]
}
