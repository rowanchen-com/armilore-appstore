#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source ../shared/scripts/common.sh
if [[ $1 == uninstall ]]; then
    containers="$(docker ps -aq 2>/dev/null || true)"
    [[ -z $containers ]] || { echo 'Remove or migrate existing containers first.' >&2; exit 1; }
fi
case "$(armilore_pkg_family)" in
    apt)
        if dpkg-query -W -f='${db:Status-Status}' docker-ce 2>/dev/null | grep -qx installed; then
            native "$1" docker-ce docker docker-ce-cli
        elif apt-cache show docker-cli 2>/dev/null | grep '^Package: docker-cli$' >/dev/null; then
            native "$1" docker.io docker docker-cli
        else
            native "$1" docker.io docker
        fi
        ;;
    dnf)
        if rpm -q docker-ce >/dev/null 2>&1; then
            native "$1" docker-ce docker docker-ce-cli
        elif dnf list --available docker-ce >/dev/null 2>&1; then
            native "$1" docker-ce docker docker-ce-cli containerd.io docker-compose-plugin
        else
            native "$1" docker docker
        fi
        ;;
    *)
        native "$1" docker docker
        ;;
esac
