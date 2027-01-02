#!/usr/bin/env bash
set -euE
trap 'echo "Container lifecycle assertion failed on line $LINENO" >&2' ERR
cd "$(dirname "$0")/../apps/dbx"
root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
export ARMILORE_ROOT="$root"
# The panel selects the catalog template and defaults the install tag to its version.
export ARMILORE_APP_VERSION=0.6.86
# Only the initial version needs a catalog template. Later tags are simulated by the Docker stub.
dir="$root/docker/apps/dbx"
mkdir "$root/bin"
export PATH="$root/bin:$PATH"
cat > "$root/bin/docker" <<'STUB'
#!/usr/bin/env bash
set -eu
state=running
if [[ -e "$ARMILORE_ROOT/stopped" ]]; then state=created; fi
case "$*" in
    inspect*)
        test -f "$ARMILORE_ROOT/current" || exit 1
        if [[ "$*" == *'{{.Id}}|{{.State.Status}}|'* ]]; then
            if [[ ${FAIL:-} == state && -f "$ARMILORE_ROOT/docker/apps/dbx/.env.next" ]]; then state=exited; fi
            printf '%s|%s|armilore-dbx' "$(cat "$ARMILORE_ROOT/cid")" "$state"
            if [[ "$*" == *StartedAt* ]]; then printf '|2026-01-01T00:00:00Z'; fi
            printf '\n'
        elif [[ "$*" == *State.Running* ]]; then
            if [[ $state == running ]]; then echo true; else echo false; fi
        elif [[ "$*" == *State.Health* ]]; then
            if [[ $state == running ]]; then echo "running healthy"; else echo "$state "; fi
        elif [[ "$*" == *State.Status* ]]; then echo "$state"
        elif [[ "$*" == *'{{.Id}}'* ]]; then
            cat "$ARMILORE_ROOT/cid"
        elif [[ "$*" == *'{{.Image}}'* ]]; then
            printf 'sha256:%064d\n' "$(tr -d '.' < "$ARMILORE_ROOT/current" | sed 's/^0*//')"
        elif [[ "$*" == *com.docker.compose.project* ]]; then echo armilore-dbx
        else echo "dbx:$(cat "$ARMILORE_ROOT/current")"; fi ;;
    "image inspect --format {{.Id}} dbx:"*) printf 'sha256:%064d\n' "$(echo "$*" | sed -e 's/^.*dbx:0*//' -e 's/\.//g')" ;;
    *"config --images"*) echo "dbx:$(sed -n 's/^APP_IMAGE_TAG=//p' "$ARMILORE_ROOT/docker/apps/dbx/.env.next")" ;;
    *"config -q"*) [[ ${FAIL:-} != config ]] ;;
    *" pull")
        if [[ ${FAIL:-} == edit ]]; then
            printf '# admin edit\n' >> "$ARMILORE_ROOT/docker/apps/dbx/.env"
        fi
        [[ ${FAIL:-} != pull ]] ;;
    *" up "*)
        if [[ "$*" == *--env-file* && ${FAIL:-} == up ]]; then exit 42; fi
        if [[ "$*" == *--env-file* && ${FAIL:-} == interrupt ]]; then exit 143; fi
        if [[ "$*" == *--no-start* ]]; then
            touch "$ARMILORE_ROOT/stopped"
        else
            rm -f "$ARMILORE_ROOT/stopped"
        fi
        seq_id=0
        if [[ -s "$ARMILORE_ROOT/seq" ]]; then seq_id="$(cat "$ARMILORE_ROOT/seq")"; fi
        printf '%d\n' "$((seq_id+1))" > "$ARMILORE_ROOT/seq"
        printf '%064d\n' "$((seq_id+1))" > "$ARMILORE_ROOT/cid"
        file="$ARMILORE_ROOT/docker/apps/dbx/.env"
        if [[ "$*" == *--env-file* ]]; then file="$file.next"; fi
        sed -n 's/^APP_IMAGE_TAG=//p' "$file" > "$ARMILORE_ROOT/current" ;;
esac
STUB
chmod +x "$root/bin/docker"
test "$(command -v docker)" = "$root/bin/docker"
mkdir -p "$dir" "$root/outside"
ln -s "$root/outside" "$dir/data"
if ARG_TAG="$ARMILORE_APP_VERSION" bash run.sh install </dev/null; then exit 1; fi
test ! -e "$dir/.env"
unlink "$dir/data"
for step in config pull up; do
    if FAIL="$step" ARG_TAG="$ARMILORE_APP_VERSION" bash run.sh install </dev/null; then exit 1; fi
    test "$(bash run.sh detect)" = absent
    test ! -e "$dir/.env"
    test ! -e "$dir/docker-compose.yml"
done
ARG_TAG="$ARMILORE_APP_VERSION" bash run.sh install </dev/null
grep -Fxq "ARMILORE_ROOT=$root" "$dir/.env"
grep -Fxq 'ARMILORE_INSTANCE_NAME=dbx' "$dir/.env"
grep -Fxq 'ARMILORE_CONTAINER_NAME=armilore-dbx' "$dir/.env"
test "$(stat -c %a "$dir/.env")" = 600
test "$(bash run.sh detect)" = $'running\t0.6.86'
for step in config pull up; do
    if FAIL="$step" ARG_TAG=0.6.87 bash run.sh upgrade; then exit 1; fi
    grep -Fxq 'APP_IMAGE_TAG=0.6.86' "$dir/.env"
    test "$(bash run.sh detect)" = $'running\t0.6.86'
done
ARG_TAG=0.6.87 bash run.sh upgrade
test "$(bash run.sh detect)" = $'running\t0.6.87'
# Rebuild is tied to the reviewed container and preserves the previous
# deployment when the image has not changed.
export ARMILORE_REBUILD_CONTAINER="$(cat "$root/cid")" ARMILORE_REBUILD_TAG=0.6.87 ARMILORE_REBUILD_STATE=running
previous="$(cat "$dir/.armilore-previous/image.id")"
if FAIL=state ARMILORE_PULL_IMAGE=1 bash run.sh rebuild; then exit 1; fi
test "$(cat "$root/cid")" = "$ARMILORE_REBUILD_CONTAINER"
if FAIL=edit ARMILORE_PULL_IMAGE=1 bash run.sh rebuild; then exit 1; fi
grep -Fxq '# admin edit' "$dir/.env"
test "$(cat "$root/cid")" = "$ARMILORE_REBUILD_CONTAINER"
FAIL=pull bash run.sh rebuild
test "$(cat "$root/cid")" != "$ARMILORE_REBUILD_CONTAINER"
if bash run.sh rebuild; then exit 1; fi
ARMILORE_REBUILD_CONTAINER="$(cat "$root/cid")"
if FAIL=up bash run.sh rebuild; then exit 1; fi
test "$(bash run.sh detect)" = $'running\t0.6.87'
test "$(cat "$dir/.armilore-previous/image.id")" = "$previous"
test ! -e "$dir/.env.next"
test ! -e "$dir/docker-compose.override.next.yml"
ARMILORE_REBUILD_CONTAINER="$(cat "$root/cid")"
if transcript="$(FAIL=interrupt bash run.sh rebuild)"; then exit 1; fi
grep -Fxq '[rollback] restored' <<<"$transcript"
test "$(cat "$dir/.armilore-previous/image.id")" = "$previous"
# The container was removed outside Armilore. Restore it from current files.
ARMILORE_REBUILD_STATE=absent
rm -f "$root/current" "$root/cid"
if FAIL=edit ARMILORE_PULL_IMAGE=1 ARMILORE_REBUILD_CONTAINER=absent bash run.sh rebuild; then exit 1; fi
test ! -e "$root/cid"
ARMILORE_REBUILD_CONTAINER=absent bash run.sh rebuild
test "$(bash run.sh detect)" = $'running\t0.6.87'
test "$(cat "$dir/.armilore-previous/image.id")" = "$previous"
export ARMILORE_ROLLBACK_IMAGE="$(printf 'sha256:%064d' 686)" ARMILORE_ROLLBACK_TAG=0.6.86
test "$(cat "$dir/.armilore-previous/image.id")" = "$ARMILORE_ROLLBACK_IMAGE"
if ARMILORE_ROLLBACK_TAG=0.6.87 bash run.sh rollback; then exit 1; fi
test "$(bash run.sh detect)" = $'running\t0.6.87'
bash run.sh rollback
test "$(bash run.sh detect)" = $'running\t0.6.86'
# A data rollback must not start the old application before its archive is restored.
ARMILORE_ROLLBACK_IMAGE="$(printf 'sha256:%064d' 687)" ARMILORE_ROLLBACK_TAG=0.6.87 ARMILORE_ROLLBACK_STOPPED=1 bash run.sh rollback
test "$(bash run.sh detect)" = $'stopped\t0.6.87'
cid="$(cat "$root/cid")"
export ARMILORE_UPGRADE_STARTED=2026-01-01T00:00:00Z
if ARMILORE_UPGRADE_STARTED=earlier ARMILORE_UPGRADE_CONTAINER="$cid" ARG_TAG=0.6.88 bash run.sh upgrade; then exit 1; fi
if ARMILORE_UPGRADE_CONTAINER="$(printf '%064d' 9000)" ARG_TAG=0.6.88 bash run.sh upgrade; then exit 1; fi
test "$(cat "$root/cid")" = "$cid"
test "$(bash run.sh detect)" = $'stopped\t0.6.87'
if transcript="$(FAIL=up ARMILORE_UPGRADE_CONTAINER="$cid" ARG_TAG=0.6.88 bash run.sh upgrade)"; then exit 1; fi
grep -Fxq '[rollback] stopped' <<<"$transcript"
test "$(bash run.sh detect)" = $'stopped\t0.6.87'
ARMILORE_UPGRADE_CONTAINER="$(cat "$root/cid")" ARG_TAG=0.6.88 bash run.sh upgrade
test "$(bash run.sh detect)" = $'running\t0.6.88'

# Exercise the same pool preparation and cleanup hooks as the transaction.
# The initial detect uses the Docker stub and leaves the new instance absent.
(
    export ARMILORE_INSTANCE_NAME=php-ci
    source ../php/run.sh detect >/dev/null
    inst="$ARMILORE_INSTANCE_NAME"
    dir="$ARMILORE_DOCKER_APPS_DIR/$inst"
    next="$dir/.env.next"
    pool="$dir/conf/php-fpm.d/tcp.conf"
    mkdir -p "$dir/conf" "$dir/logs"
    action=install
    wanted="$(sed -n 's/^version: "\([^"]*\)"$/\1/p' data.yml)"
    ARG_TAG="$wanted"
    write_env "$next"
    grep -Fxq 'PHP_BIND_HOST=127.0.0.1' "$next"
    grep -Fxq 'PHP_FPM_PORT=9000' "$next"
    grep -Fxq 'ARMILORE_PACKAGE_MIRROR=default' "$next"
    for bad in 0 65536 0123; do
        if compose_port 9000 "$bad"; then exit 1; fi
    done
    for bad in 999.0.0.1 01.2.3.4 deadbeef ::1::1 1:2:3; do
        if compose_bind_host "$bad"; then exit 1; fi
    done
    if php_mirror_host unknown; then exit 1; fi
    ARG_BIND=2001:db8::1 ARG_FPM_PORT=9001 ARG_PACKAGE_MIRROR=ustc write_env "$next"
    grep -Fxq 'PHP_BIND_HOST=[2001:db8::1]' "$next"
    grep -Fxq 'PHP_FPM_PORT=9001' "$next"
    grep -Fxq 'ARMILORE_PACKAGE_MIRROR=ustc' "$next"
    prepare_install
    grep -Fxq "listen = $ARMILORE_DOCKER_DIR/run/php/$inst/php-fpm.sock" "$dir/conf/php-fpm.d/www.conf"
    render_network() { printf '    network_mode: %s\n' "$network_mode"; }
    candidate=(render_network)
    network_mode=bridge
    php_prepare_tcp
    test "$php_tcp_binding" = '2001:db8::1|9001'
    grep -Fxq '[tcp]' "$pool"
    grep -Fxq 'listen = 0.0.0.0:9000' "$pool"
    grep -Fxq 'pm = ondemand' "$pool"
    grep -Fxq 'pm.process_idle_timeout = 30s' "$pool"
    finish_deploy 1
    test ! -e "$pool"
    php_prepare_tcp
    sed -i 's/^pm.max_children = 8$/pm.max_children = 12/' "$pool"
    network_mode=host
    action=rollback
    if php_prepare_tcp; then exit 1; fi
    printf 'APP_IMAGE_TAG=%s\n' "$wanted" > "$next"
    php_prepare_tcp
    test ! -e "$pool"
    grep -Fxq 'pm.max_children = 12' "$pool.disabled"
    finish_deploy 1
    grep -Fxq 'pm.max_children = 12' "$pool"
    php_prepare_tcp
    finish_deploy 0
    test ! -e "$pool"
    network_mode=bridge
    php_prepare_tcp
    grep -Fxq 'pm.max_children = 12' "$pool"
    finish_deploy 1
    test ! -e "$pool"
    grep -Fxq 'pm.max_children = 12' "$pool.disabled"
)
echo "Container lifecycle passed"
