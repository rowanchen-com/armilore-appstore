#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 077

export ARMILORE_ROOT="${ARMILORE_ROOT:-/opt/armilore}"
ARMILORE_DOCKER_DIR="$ARMILORE_ROOT/docker"
ARMILORE_DOCKER_APPS_DIR="$ARMILORE_DOCKER_DIR/apps"
ARMILORE_SITES_DIR="$ARMILORE_ROOT/sites"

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
