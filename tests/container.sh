#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/../apps/dbx"
root="$(mktemp -d)"
trap 'rm -rf -- "$root"' EXIT
export ARMILORE_ROOT="$root"
dir="$root/docker/apps/dbx"
mkdir "$root/bin"
export PATH="$root/bin:$PATH"
cat > "$root/bin/docker" <<'STUB'
#!/usr/bin/env bash
set -eu
case "$*" in
    inspect*)
        test -f "$ARMILORE_ROOT/current" || exit 1
        if [[ "$*" == *State.Running* ]]; then echo true
        elif [[ "$*" == *com.docker.compose.project* ]]; then echo armilore-dbx
        else echo "dbx:$(cat "$ARMILORE_ROOT/current")"; fi ;;
    *"config --images"*) echo "dbx:$(sed -n 's/^APP_IMAGE_TAG=//p' "$ARMILORE_ROOT/docker/apps/dbx/.env.next")" ;;
    *"config -q"*) [[ ${FAIL:-} != config ]] ;;
    *" pull") [[ ${FAIL:-} != pull ]] ;;
    *" up "*)
        if [[ "$*" == *--env-file* && ${FAIL:-} == up ]]; then exit 42; fi
        file="$ARMILORE_ROOT/docker/apps/dbx/.env"
        if [[ "$*" == *--env-file* ]]; then file="$file.next"; fi
        sed -n 's/^APP_IMAGE_TAG=//p' "$file" > "$ARMILORE_ROOT/current" ;;
esac
STUB
chmod +x "$root/bin/docker"
test "$(command -v docker)" = "$root/bin/docker"
for step in config pull up; do
    if FAIL="$step" bash run.sh install </dev/null; then exit 1; fi
    test "$(bash run.sh detect)" = absent
    test ! -e "$dir/.env"
    test ! -e "$dir/docker-compose.yml"
done
bash run.sh install </dev/null
test "$(bash run.sh detect)" = $'running\t0.6.83\t'
for step in config pull up; do
    if FAIL="$step" ARG_TAG=0.6.84 bash run.sh upgrade; then exit 1; fi
    grep -q '^APP_IMAGE_TAG=0.6.83$' "$dir/.env"
    test "$(bash run.sh detect)" = $'running\t0.6.83\t'
done
ARG_TAG=0.6.84 bash run.sh upgrade
test "$(bash run.sh detect)" = $'running\t0.6.84\t'
bash run.sh rollback
test "$(bash run.sh detect)" = $'running\t0.6.83\t'
echo "Container lifecycle passed"
