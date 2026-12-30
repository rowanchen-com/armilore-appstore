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
    [[ ! -L "$backup_dir" ]] || return 1
    mkdir -p "$backup_dir" || return 1
    stamp=$(date -u +%Y%m%d-%H%M%S-%N)
}

# Publish the checksum first. A failed or interrupted dump must not become selectable.
publish_backup() {
    local dest="$1"
    [[ -f $dest.part && -s $dest.part && ! -L $dest.part ]] || return 1
    sha256sum < "$dest.part" | cut -d' ' -f1 > "$dest.sha256.part" || return 1
    [[ $(stat -c %s "$dest.sha256.part") == 65 ]] || return 1
    ln -T -- "$dest.sha256.part" "$dest.sha256" || return 1
    if ! ln -T -- "$dest.part" "$dest"; then
        rm -f -- "$dest.sha256"
        return 1
    fi
    rm -f -- "$dest.part" "$dest.sha256.part"
    printf '%s\n' "$dest"
}

verify_backup() {
    local file="$1" expected
    [[ -d $backup_dir && ! -L $backup_dir && -f $file && -s $file && ! -L $file ]] || return 1
    [[ $(stat -c %u:%a "$file") == 0:600 ]] || return 1
    [[ -f $file.sha256 && ! -L $file.sha256 && $(stat -c %u:%a "$file.sha256") == 0:600 ]] || {
        echo "Missing or invalid backup checksum file" >&2
        return 1
    }
    [[ $(stat -c %s "$file.sha256") == 65 ]] || return 1
    expected=$(<"$file.sha256")
    [[ $expected =~ ^[0-9a-f]{64}$ && $(sha256sum < "$file" | cut -d' ' -f1) == "$expected" ]] || {
        echo "Backup checksum mismatch" >&2
        return 1
    }
}

armilore_arch() {
    case "$(uname -m)" in
        x86_64|amd64) echo "amd64" ;;
        aarch64|arm64) echo "arm64" ;;
        *) echo "Unsupported CPU architecture: $(uname -m)" >&2; exit 1 ;;
    esac
}

armilore_package_manager() {
    [[ $2 =~ ^[0-9]+(\.[0-9]+)*$ ]] || return 1
    case "$1:$2." in
        debian:12.*|debian:13.*|ubuntu:22.04.*|ubuntu:24.04.*|ubuntu:26.04.*) echo apt ;;
        rocky:9.*|rocky:10.*|almalinux:9.*|almalinux:10.*|opencloudos:9.*) echo dnf ;;
        *) return 1 ;;
    esac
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
