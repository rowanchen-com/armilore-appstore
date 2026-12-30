#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../apps"
source ./shared/scripts/deploy.sh
root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
active=1
systemctl() {
    case "$1" in
        show) if (( active )); then echo active; else echo inactive; fi ;;
        stop) active=0 ;;
        is-active) (( active == 1 )) || return 3 ;;
        restart)
            if [[ $(cat "$root/server/VERSION") == new && $fault == restart ]]; then return 1; fi
            active=1 ;;
    esac
    return 0
}
mkdir -p "$root/server"/{sbin,conf,logs}
echo old > "$root/server/VERSION"
echo old > "$root/server/sbin/app"
echo keep > "$root/server/conf/app"
echo untouched > "$root/server/logs/current"
attempt() (
    set -eu
    stage="$(mktemp -d "$root/stage-XXXXXX")"
    bundle="$root/bundle"
    mkdir -p "$stage/sbin" "$stage/lib"
    echo extra > "$stage/lib/new"
    # Emulate interruption just before and just after the first rename.
    mv() {
        if [[ "$*" == *"$root/server/sbin "* && "$*" == *"/.previous-"*"/sbin" ]]; then
            if [[ $fault == before_move ]]; then exit 143; fi
            command mv "$@"
            if [[ $fault == after_move ]]; then exit 143; fi
        else
            command mv "$@"
        fi
    }
    echo new > "$stage/sbin/app"
    echo new > "$stage/VERSION"
    deployment_begin "$root/server" "qa-$RANDOM.service" conf
    deployment_unit_file="$root/qa.service"
    deployment_swap sbin lib VERSION
    echo changed > "$root/server/conf/app"
    if [[ $fault == config ]]; then exit 1; fi
    deployment_start upgrade
    deployment_ok=1
)
for fault in before_move after_move config restart; do
    set +e
    attempt
    result=$?
    set -e
    test "$result" != 0
    test "$(cat "$root/server/VERSION")" = old
    test "$(cat "$root/server/sbin/app")" = old
    test ! -e "$root/server/lib"
    test "$(cat "$root/server/conf/app")" = keep
    test "$(cat "$root/server/logs/current")" = untouched
done
fault=none
attempt
test "$(cat "$root/server/sbin/app")" = new
test "$(cat "$root/server/VERSION")" = new
echo "Native deployment checks passed"
