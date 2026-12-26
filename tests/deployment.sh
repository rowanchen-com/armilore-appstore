#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../apps"
source ./shared/scripts/deploy.sh
root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
systemctl() {
    if [[ $1 == restart && $(cat "$root/server/VERSION") == new && $fault == restart ]]; then return 1; fi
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
    mkdir -p "$stage/sbin"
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
for fault in config restart; do
    set +e
    attempt
    result=$?
    set -e
    test "$result" != 0
    test "$(cat "$root/server/VERSION")" = old
    test "$(cat "$root/server/sbin/app")" = old
    test "$(cat "$root/server/conf/app")" = keep
    test "$(cat "$root/server/logs/current")" = untouched
done
fault=none
attempt
test "$(cat "$root/server/sbin/app")" = new
test "$(cat "$root/server/VERSION")" = new
echo "Native deployment checks passed"
