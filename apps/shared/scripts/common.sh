#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 077

export ARMILORE_ROOT="${ARMILORE_ROOT:-/opt/armilore}"
ARMILORE_DOCKER_DIR="$ARMILORE_ROOT/docker"
ARMILORE_DOCKER_APPS_DIR="$ARMILORE_DOCKER_DIR/apps"
# The installer may supply a shared site root. Once persisted, Compose must
# resolve this variable from the selected deployment (including on rollback).
ARMILORE_SITES_DIR="${ARMILORE_SITES_DIR:-$ARMILORE_ROOT/sites}"
export -n ARMILORE_SITES_DIR

validate_sites_dir() {
    local path="$1" part
    [[ $path =~ ^/[a-zA-Z0-9._/-]+$ && $path != */ && $path != *//* &&
        ! $path =~ (^|/)\.{1,2}(/|$) ]] || return 2
    if [[ $path != "$ARMILORE_ROOT/sites" ]]; then
        for part in /bin /boot /dev /etc /lib /lib64 /proc /root /run /sbin /sys /usr /tmp \
            /var/lib /var/log /var/run "$ARMILORE_ROOT"/{backup,panel,docker}; do
            [[ "$path/" != "$part/"* && "$part/" != "$path/"* ]] || return 2
        done
    fi
    while [[ -n $path ]]; do
        [[ ! -L $path && ( ! -e $path || -d $path ) ]] || return 2
        path="${path%/*}"
    done
}

prepare_sites_dir() {
    validate_sites_dir "$ARMILORE_SITES_DIR" || return 2
    if [[ ! -d $ARMILORE_SITES_DIR ]]; then
        mkdir -p -m 0711 -- "$ARMILORE_SITES_DIR"
    elif [[ $ARMILORE_SITES_DIR == "$ARMILORE_ROOT/sites" ]]; then
        chmod go+x "$ARMILORE_SITES_DIR"
    fi
}

install_default() {
    local name="$1" version="$2" dest="$3" src
    [[ $name =~ ^[a-z][a-z0-9-]*\.(ini|conf|toml|json|yml)$ &&
       $name != docker-compose.yml && $name != data.yml &&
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
