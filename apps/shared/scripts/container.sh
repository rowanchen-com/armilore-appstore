#!/usr/bin/env bash
set -euo pipefail

compose_port() {
    local port="${2:-${ARG_PORT:-$1}}"
    [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || {
        echo 'Invalid host port' >&2
        return 2
    }
    printf '%s' "$port"
}

# Read an individual generated setting, never evaluate a deployment's .env.
compose_setting() {
    local file="$1" key="$2" value=''
    [[ ! -L $file && ( ! -e $file || -f $file ) && $key =~ ^[A-Z_]+$ ]] || return 2
    if [[ -f $file ]]; then value="$(sed -n "s/^$key=//p" "$file")" || return 1; fi
    printf '%s' "${value:-$3}"
}

compose_password() {
    local password
    IFS= read -r password && [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || {
        echo 'Invalid initialization password' >&2
        return 2
    }
    printf '%s' "$password"
}

# Public settings only. Secrets stay in the mode-0600 project .env.
compose_config() {
    local file="$1" parent="${1%/*}"
    [[ $file == "$ARMILORE_DOCKER_APPS_DIR/"*/*/* && ! -L $parent && ! -L $file ]] || return 1
    mkdir -p -- "$parent"
    chmod 0755 "$parent"
    if [[ -e $file ]]; then
        [[ -f $file ]] || return 1
        cat >/dev/null
    else
        (set -o noclobber; cat >"$file") || return 1
        chmod 0644 "$file"
    fi
}

# Workbench hooks run against the same immutable container ID that we inspected.
compose_container_id() {
    [[ ${ARMILORE_INSTANCE_NAME:?} =~ ^[a-z0-9][a-z0-9_-]{0,63}$ ]] || return 2
    local project="armilore-$ARMILORE_INSTANCE_NAME"
    local name="${ARMILORE_CONTAINER_NAME:-$project}" current
    [[ $name =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ ]] || return 2
    current="$(docker inspect --type container --format '{{.Id}}|{{.State.Running}}|{{index .Config.Labels "com.docker.compose.project"}}' "$name")" || return 1
    local id="${current%%|*}"
    [[ $id =~ ^[0-9a-f]{64}$ && $current == "$id|true|$project" ]] || {
        echo 'Managed container is not running or its ownership changed' >&2
        return 1
    }
    printf '%s' "$id"
}

_compose_ipv4() {
    local octets part
    [[ $1 =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
    IFS=. read -ra octets <<< "$1"
    for part in "${octets[@]}"; do
        [[ $part != 0?* ]] && (( part <= 255 )) || return 1
    done
}

# Parse literal addresses only. A hostname must never trigger DNS resolution
# in a generated listener. An embedded IPv4 suffix occupies two IPv6 groups.
_compose_ip() {
    local ip="$1" groups group compressed=0
    if [[ $ip != *:* ]]; then _compose_ipv4 "$ip"; return; fi
    [[ $ip =~ ^[0-9a-fA-F:.]{2,45}$ && $ip != *:::* &&
       ( $ip != :* || $ip == ::* ) && ( $ip != *: || $ip == *:: ) ]] || return 1
    if [[ $ip == *.* ]]; then
        _compose_ipv4 "${ip##*:}" || return 1
        ip="${ip%:*}:0:0"
    fi
    if [[ $ip == *::* ]]; then
        [[ ${ip#*::} != *::* ]] || return 1
        compressed=1
        ip="${ip/::/:}"
        ip="${ip#:}"
        ip="${ip%:}"
    fi
    if [[ -z $ip ]]; then return 0; fi
    IFS=: read -ra groups <<< "$ip"
    for group in "${groups[@]}"; do
        [[ $group =~ ^[a-fA-F0-9]{1,4}$ ]] || return 1
    done
    (( compressed ? ${#groups[@]} < 8 : ${#groups[@]} == 8 ))
}

# Compose short port syntax requires brackets around IPv6 host addresses.
compose_bind_host() {
    local address="${1:-${ARG_BIND:-127.0.0.1}}"
    _compose_ip "$address" || { echo "Invalid bind address" >&2; return 2; }
    if [[ $address == *:* ]]; then printf '[%s]' "$address"; else printf '%s' "$address"; fi
}

# Keep local settings separate from the upstream Compose template.
_write_compose_override() {
    local override_file="$1" service_name="$2"
    local cname="${ARMILORE_CONTAINER_NAME:-}"
    local restart="${ARMILORE_RESTART_POLICY:-}"
    local cpu="${ARMILORE_CPU_LIMIT:-}"
    local mem="${ARMILORE_MEMORY_LIMIT:-}"
    local shares="${ARMILORE_CPU_SHARES:-0}" weight="${ARMILORE_BLKIO_WEIGHT:-0}"
    [[ -z $restart || $restart =~ ^(always|unless-stopped|on-failure|no)$ ]] || return 2
    [[ -z $cpu || $cpu =~ ^(0|[1-9][0-9]*)(\.[0-9]{1,2})?$ ]] || return 2
    [[ -z $mem || $mem =~ ^(0|[1-9][0-9]*)(\.[0-9]{1,2})?[MG]$ ]] || return 2
    [[ $shares =~ ^(0|[1-9][0-9]{0,5})$ && $weight =~ ^(0|[1-9][0-9]{0,3})$ ]] || return 2
    (( (shares == 0 || (shares >= 2 && shares <= 262144)) &&
       (weight == 0 || (weight >= 10 && weight <= 1000)) )) || return 2

    local mappings="${ARMILORE_MAPPINGS_FILE:-}" line
    if [[ -n $mappings ]]; then
        [[ ${mappings%/*/*} == "${ARMILORE_ROOT:?}/panel/tmp" &&
            ${mappings##*/} == mappings.yml && ${mappings%/*} =~ /\.armilore-stage-[0-9a-f-]{36}$ &&
            ! -L ${mappings%/*} && ! -L $mappings && -f $mappings && -s $mappings &&
            $(stat -c '%s' -- "$mappings") -le 524288 ]] || return 2
    fi
    if [[ -z $mappings && -z $cname && -z $restart && -z $cpu && -z $mem && $shares == 0 && $weight == 0 ]]; then
        rm -f "$override_file"
        return 0
    fi

    {
        printf 'services:\n'
        printf '  %s:\n' "$service_name"
        # A valid instance name can also be a YAML number or boolean.
        [[ -n $cname ]] && printf '    container_name: "%s"\n' "$cname"
        [[ -n $restart ]] && printf '    restart: "%s"\n' "$restart"
        [[ -n $cpu ]] && printf '    cpus: %s\n' "$cpu"
        if [[ -n $mem ]]; then printf '    mem_limit: %s\n' "$mem"; fi
        if (( shares )); then printf '    cpu_shares: %s\n' "$shares"; fi
        if (( weight )); then printf '    blkio_config:\n      weight: %s\n' "$weight"; fi
        # The panel serializes one JSON value per service property. Never
        # evaluate these lines or load container variables in the host shell.
        if [[ -n $mappings ]]; then
            while IFS= read -r line; do
                [[ $line =~ ^"    "(ports|volumes|environment|extra_hosts)": " ]] || return 2
                printf '%s\n' "$line" || return 1
            done < "$mappings" || return 1
        fi
    } > "$override_file"
    chmod 600 "$override_file"
}

# An image pin can be the only property in a generated override. Keep the
# service a valid mapping when removing the pin for an upgrade or a rebuild.
_clear_compose_image() {
    local dest="$1" name="$2"
    sed -i '/^    image: /d' "$dest" || return 1
    if ! grep -Eq '^    [a-z_]+:' "$dest"; then
        printf '    container_name: "%s"\n' "$name" >> "$dest"
    fi
}

# Only touch the panel-generated override, never the user's Compose template.
# A local alias preserves .Config.Image's tag for detection and leaves the
# registry tag used by other projects untouched.
_pin_compose_image() {
    local dest="$1" service="$2" image_id="$3" image_tag="$4"
    [[ $image_id =~ ^sha256:[a-f0-9]{64}$ && $image_tag =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ ]] || return 1
    local ref="armilore-restore/${image_id#sha256:}:$image_tag"
    docker image tag "$image_id" "$ref" || return 1
    if [[ -f $dest ]]; then
        # A generated local layer may already override the service image.
        sed -i '/^    image: /d' "$dest" || return 1
    else
        printf 'services:\n  %s:\n' "$service" > "$dest" || return 1
    fi
    printf '    image: %s\n' "$ref" >> "$dest"
}

# Resolve an immutable registry reference while the original tag still points
# to the running image. Never pull a mutable tag in the recovery path.
_save_image() {
    local dest="$1" image_id="$2" original="$3"
    local repo="${original%:*}" ref
    [[ $image_id =~ ^sha256:[a-f0-9]{64}$ ]] || return 1
    printf '%s\n' "$image_id" > "$dest/image.id"
    while IFS= read -r ref; do
        if [[ ${ref%@*} == "$repo" && $ref =~ @sha256:[a-f0-9]{64}$ ]]; then
            printf '%s\n' "$ref" > "$dest/image.digest"
            break
        fi
    done < <(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$image_id")
}

_remove_compose_history() {
    local path="$1"
    rm -f -- "$path/.env" "$path/docker-compose.yml" "$path/docker-compose.override.yml" "$path/image.id" "$path/image.digest"
    rmdir -- "$path"
}

# Fail closed when the daemon is unavailable. An inspect error alone doesn't
# establish that the previous service was removed.
_check_rebuild_target() {
    local name="$1" project="$2" expected="$3" other current
    if [[ $expected == absent ]]; then
        other="$(docker container ls -a --filter "label=com.docker.compose.project=$project" --format '{{.ID}}')" || return 1
        [[ -z $other ]] || return 1
        other="$(docker container ls -a --filter "name=$name" --format '{{.Names}}')" || return 1
        if grep -Fxq -- "$name" <<< "$other"; then return 1; fi
    else
        [[ $expected =~ ^[0-9a-f]{64}$ ]] || return 1
        current="$(docker inspect --type container --format '{{.Id}}|{{.State.Status}}|{{index .Config.Labels "com.docker.compose.project"}}' "$name")" || return 1
        [[ $current == "$expected|${ARMILORE_REBUILD_STATE:?}|$project" ]] || return 1
    fi
}

# A cold application archive belongs to one stopped container. A container
# restarted or exchanged by an operator after the backup invalidates it.
_check_upgrade_target() {
    local name="$1" project="$2" expected="$3" current
    [[ $expected =~ ^[a-f0-9]{64}$ ]] || return 1
    local started="${ARMILORE_UPGRADE_STARTED:?Missing backup start time}"
    current="$(docker inspect --type container --format '{{.Id}}|{{.State.Status}}|{{index .Config.Labels "com.docker.compose.project"}}|{{.State.StartedAt}}' "$name")" || return 1
    [[ $current == "$expected|exited|$project|$started" || $current == "$expected|created|$project|$started" ]]
}

# Keep the waiting shell alive until the transaction shell has finished its
# EXIT trap. A caught signal (unlike SIG_IGN) resets in the subshell.
container_compose_app() {
    case "$1" in
        install|upgrade|rollback|reconfigure|rebuild) trap ':' TERM INT ;;
    esac
    _compose_action "$@"
}

_compose_action() (
    local action="$1" id="$2" mounts_csv="$3" service_name="${4:-$2}"
    if [[ $action == install || $action == reconfigure ]]; then
        [[ ${ARG_TAG:-} =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo 'Invalid image tag' >&2; exit 2; }
    fi
    # A reviewed release rebuild stages the new recipe, but must still
    # validate the original deployment and force a new container.
    local release_rebuild=0
    if [[ $action == rebuild && ${ARMILORE_REBUILD_RELEASE:-0} == 1 ]]; then
        [[ ${ARMILORE_PULL_IMAGE:-0} == 1 && ${ARG_TAG:?} == "${ARMILORE_APP_VERSION:?}" ]] || exit 2
        release_rebuild=1
    fi
    local template=''
    if [[ $action == install || ( ( $action == upgrade || $release_rebuild == 1 ) && ${ARMILORE_REFRESH_TEMPLATE:-0} == 1 ) ]]; then
        # The panel selects a catalog directory separately from the image tag.
        local release="${ARMILORE_APP_VERSION:?Missing catalog version}"
        [[ $release =~ ^[0-9]+(\.[0-9]+){1,3}$ ]] || { echo 'Invalid catalog version' >&2; exit 2; }
        template="$PWD/versions/$release/docker-compose.yml"
    fi
    local inst="${ARMILORE_INSTANCE_NAME:-$id}"
    [[ $inst =~ ^[a-z0-9][a-z0-9_-]{0,63}$ ]] || { echo 'Invalid instance name' >&2; exit 2; }
    [[ ! -L $ARMILORE_DOCKER_DIR && ! -L $ARMILORE_DOCKER_APPS_DIR ]] || exit 1
    local project="armilore-$inst" dir="$ARMILORE_DOCKER_APPS_DIR/$inst"
    local cname="${ARMILORE_CONTAINER_NAME:-$project}"
    [[ $cname =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ ]] || { echo 'Invalid container name' >&2; exit 2; }
    local current_name="${ARMILORE_CURRENT_NAME:-$cname}"
    if [[ $action == reconfigure && -z ${ARMILORE_CURRENT_NAME:-} ]]; then current_name="$project"; fi
    if [[ $action == rollback && -n ${ARMILORE_ROLLBACK_NAME:-} ]]; then cname="$ARMILORE_ROLLBACK_NAME"; fi
    [[ $cname =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ && $current_name =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ ]] || exit 2
    export ARMILORE_CONTAINER_NAME="$cname" ARMILORE_INSTANCE_NAME="$inst"
    local suffix="${ARMILORE_TAG_SUFFIX:-}"
    local file="$dir/docker-compose.yml" override="$dir/docker-compose.override.yml"
    local next="$dir/.env.next" override_next="$dir/docker-compose.override.next.yml"
    local compose_backup="$dir/docker-compose.prev.yml"
    local state image tag old_image='' old_image_id=''
    local last="$dir/.armilore-previous"
    local snapshot='' old_snapshot=''
    local item
    for item in "$dir/.env" "$dir/.env.previous" "$compose_backup" "$last"; do
        [[ ! -L $item ]] || { echo 'Unexpected link in project state' >&2; exit 1; }
    done
    [[ ! -L "$dir" && ! -L "$file" && ! -L "$override" && ! -L "$next" && ! -L "$override_next" ]] || { echo 'Unexpected symlink in managed project' >&2; exit 1; }
    for item in "$last/.env" "$last/docker-compose.yml" "$last/docker-compose.override.yml" "$last/image.id" "$last/image.digest"; do
        [[ ! -L $item ]] || { echo 'Unexpected link in rollback configuration' >&2; exit 1; }
    done
    local compose=(docker compose -p "$project" --project-directory "$dir" -f "$file")
    if [[ -f $override ]]; then
        compose+=(-f "$override")
    fi

    if [[ $action == detect ]]; then
        if [[ ! -f $file ]]; then
            local existing
            existing="$(docker ps -aq --filter "label=com.docker.compose.project=$project")" || { echo unknown; return; }
            if [[ -n $existing ]]; then echo error; else echo absent; fi
            return
        fi
        if [[ -f $override ]]; then
            local saved_cname
            # Earlier overrides stored the same value without quotes.
            saved_cname="$(sed -nE 's/^[[:space:]]*container_name:[[:space:]]*"?([A-Za-z0-9][A-Za-z0-9_.-]{0,127})"?[[:space:]]*$/\1/p' "$override" | head -n1)"
            [[ -n $saved_cname ]] && cname="$saved_cname"
        fi
        if ! state="$(docker inspect --type container --format '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}' "$cname" 2>/dev/null)"; then
            docker info >/dev/null 2>&1 || { echo unknown; return; }
            echo absent
            return
        fi
        local owner
        owner="$(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.project"}}' "$cname")"
        [[ $owner == "$project" ]] || { echo unknown; return; }
        case "$state" in
            'running healthy'|'running '|running) state=running ;;
            'running starting'|restarting*) state=starting ;;
            paused*) state=paused ;;
            exited*|created*) state=stopped ;;
            *) state=error ;;
        esac
        image="$(docker inspect --type container --format '{{.Config.Image}}' "$cname")"
        tag="${image##*:}"
        [[ $tag == *"$suffix" ]] || { echo error; return; }
        printf '%s\t%s\n' "$state" "${tag%"$suffix"}"
        return
    fi

    docker compose version >/dev/null
    umask 077
    case "$action" in
        install|upgrade|rollback|reconfigure|rebuild)
            mkdir -p "$dir"
            local pull_flag="${ARMILORE_PULL_IMAGE:-1}"
            local missing=0 reviewed='' offline_id='' stopped=0
            if [[ $action == upgrade && -n ${ARMILORE_UPGRADE_CONTAINER:-} ]]; then
                offline_id="$ARMILORE_UPGRADE_CONTAINER"
                _check_upgrade_target "$current_name" "$project" "$offline_id" || { echo 'Backup target changed' >&2; exit 1; }
            fi
            if [[ $action == rollback && ${ARMILORE_ROLLBACK_STOPPED:-0} == 1 ]]; then stopped=1; fi
            if [[ $action == rebuild ]]; then
                reviewed="${ARMILORE_REBUILD_CONTAINER:?Review the deployment before rebuilding}"
                pull_flag="${ARMILORE_PULL_IMAGE:-0}"
                _check_rebuild_target "$current_name" "$project" "$reviewed" || { echo 'Deployment changed. Review the rebuild again.' >&2; exit 1; }
                if [[ $reviewed == absent ]]; then missing=1; fi
            fi
            local custom_compose="${ARMILORE_CUSTOM_COMPOSE_FILE:-}"
            if [[ -n $custom_compose && ! -s $custom_compose ]]; then
                echo 'Missing or empty Compose file' >&2
                exit 1
            fi
            local created=0 changing=0 backed_compose=0 preserve=0 record_history=1
            local candidate=(docker compose -p "$project" --project-directory "$dir" -f "$file")
            local old_tag='' original_id='' owner='' previous_id='' wanted='' old_state=''
            cleanup() {
                local code=$? config_restored=1
                trap - EXIT
                trap '' TERM INT
                set +e
                # Restore application configuration before restarting the old image.
                if declare -F finish_deploy >/dev/null; then
                    if ! finish_deploy "$code"; then
                        config_restored=0
                        echo '[warning] application configuration cleanup failed' >&2
                    fi
                fi
                if (( code != 0 && changing )); then
                    echo '[rollback] started'
                    if [[ $action == install || $missing == 1 ]]; then
                        # A failure may happen after one of the final renames.
                        local teardown=(docker compose -p "$project" --project-directory "$dir" -f "$file")
                        if [[ -f $override_next ]]; then teardown+=(-f "$override_next")
                        elif [[ -f $override ]]; then teardown+=(-f "$override"); fi
                        if [[ -f $next ]]; then teardown+=(--env-file "$next"); fi
                        if "${teardown[@]}" down; then
                            echo '[rollback] restored'
                        else
                            preserve=1
                            echo '[rollback] failed'
                            echo "[rollback] teardown failed; project files retained at $dir" >&2
                        fi
                    else
                        # Do not restart a previous host-network deployment if
                        # its private configuration could not be restored.
                        local restored="$config_restored"
                        export ARMILORE_CONTAINER_NAME="$current_name"
                        cp -p "$snapshot/docker-compose.yml" "$file" || restored=0
                        cp -p "$snapshot/.env" "$dir/.env" || restored=0
                        if [[ -f "$snapshot/docker-compose.override.yml" ]]; then
                            cp -p "$snapshot/docker-compose.override.yml" "$override" || restored=0
                        else
                            rm -f "$override" || restored=0
                        fi
                        original_id="$(docker image inspect --format '{{.Id}}' "$old_image" 2>/dev/null)"
                        if [[ $old_image_id != "$original_id" ]]; then
                            _pin_compose_image "$override" "$service_name" "$old_image_id" "$old_tag$suffix" || restored=0
                        fi
                        local restore=(docker compose -p "$project" --project-directory "$dir" -f "$file")
                        if [[ -f $override ]]; then restore+=(-f "$override"); fi
                        local expected_running=true
                        restore+=(up --force-recreate --pull never)
                        # Once compose up begins, the new service may have
                        # migrated the data. Never start the old image on it.
                        if [[ $old_state == running && -z $offline_id ]]; then
                            restore+=(-d --wait)
                        else
                            restore+=(--no-start)
                            expected_running=false
                        fi
                        if (( restored )) && "${restore[@]}" &&
                            [[ $(docker inspect --type container --format '{{.Image}}' "$current_name") == "$old_image_id" &&
                               $(docker inspect --type container --format '{{.State.Running}}' "$current_name") == "$expected_running" &&
                               $(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.project"}}' "$current_name") == "$project" ]]; then
                            if [[ -n $offline_id ]]; then
                                echo '[rollback] stopped'
                            else
                                echo '[rollback] restored'
                            fi
                        else
                            echo '[rollback] failed'
                            echo "[rollback] prior configuration retained at $snapshot" >&2
                            snapshot=''
                        fi
                    fi
                fi
                if (( code != 0 )) && [[ -n $old_snapshot && -d $old_snapshot && ! -e $last ]]; then
                    mv "$old_snapshot" "$last" || echo "[rollback] retained history at $old_snapshot" >&2
                fi
                if (( preserve )); then exit "$code"; fi
                rm -f "$next" "$override_next"
                if (( code != 0 && created )); then rm -f "$file" "$override"; fi
                if (( code != 0 && ! changing && backed_compose )) && [[ -f $compose_backup ]]; then
                    mv -f "$compose_backup" "$file"
                fi
                if [[ -n $snapshot && -d $snapshot ]]; then
                    _remove_compose_history "$snapshot"
                fi
                exit "$code"
            }
            trap cleanup EXIT
            trap 'exit 143' TERM INT
            rm -f "$override_next" "$next"
            if [[ $action != install ]]; then
                [[ -f $file && -f "$dir/.env" ]] || { echo 'Missing active deployment' >&2; exit 1; }
                if (( ! missing )); then
                    owner="$(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.project"}}' "$current_name")"
                    [[ $owner == "$project" ]] || { echo 'Container belongs to a different project' >&2; exit 1; }
                    old_state="$(docker inspect --type container --format '{{.State.Status}}' "$current_name")"
                    case "$old_state" in
                        running|created|exited) ;;
                        paused) echo 'Resume the container before changing the deployment' >&2; exit 1 ;;
                        *) echo "Cannot replace a container in state $old_state" >&2; exit 1 ;;
                    esac
                    old_image="$(docker inspect --type container --format '{{.Config.Image}}' "$current_name")"
                    old_image_id="$(docker inspect --type container --format '{{.Image}}' "$current_name")"
                    old_tag="$(sed -n 's/^APP_IMAGE_TAG=//p' "$dir/.env")"
                    [[ -n $old_tag && ${old_image##*:} == "$old_tag$suffix" ]] || { echo 'Running image and deployment differ' >&2; exit 1; }
                fi
                snapshot="$(mktemp -d "$dir/.armilore-state-XXXXXXXX")"
                cp -p "$file" "$dir/.env" "$snapshot/"
                if [[ -f $override ]]; then cp -p "$override" "$snapshot/"; fi
                if (( ! missing )); then _save_image "$snapshot" "$old_image_id" "$old_image"; fi
            fi

            if [[ $action == install ]]; then
                docker info >/dev/null
                if [[ -e $file || -e $override ]]; then
                    echo "Existing Compose configuration in $dir; select a different instance name" >&2
                    exit 1
                fi
                if docker inspect --type container "$cname" >/dev/null 2>&1; then
                    echo "Container $cname already exists" >&2
                    exit 1
                fi
                IFS=, read -ra mount_dirs <<< "$mounts_csv"
                for m in "${mount_dirs[@]}"; do
                    [[ -n $m ]] || continue
                    [[ $m =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ && ! -L $dir/$m ]] || {
                        echo 'Invalid mount directory' >&2
                        exit 1
                    }
                    mkdir -p "$dir/$m"
                done
                if [[ -n $custom_compose ]]; then
                    created=1
                    cp "$custom_compose" "$file"
                elif [[ ! -e $file ]]; then
                    created=1
                    cp "$template" "$file"
                fi
                write_env "$next"
                _write_compose_override "$override_next" "$service_name"
            elif [[ $action == rebuild && $release_rebuild == 0 ]]; then
                cp -p "$snapshot/.env" "$next"
                if [[ -f $snapshot/docker-compose.override.yml ]]; then
                    cp -p "$snapshot/docker-compose.override.yml" "$override_next"
                fi
                if [[ $pull_flag == 1 && -f $override_next ]] && grep -q '^    image: armilore-restore/' "$override_next"; then
                    echo 'Use Upgrade to replace the pinned recovery image' >&2
                    exit 1
                fi
            elif [[ $action == reconfigure ]]; then
                test -f "$file" && test -f "$dir/.env" || exit 1
                if [[ -n $custom_compose ]]; then
                    cp "$file" "$compose_backup"
                    backed_compose=1
                    cp "$custom_compose" "$file"
                fi
                write_env "$next"
                _write_compose_override "$override_next" "$service_name"
            else
                test -f "$file" && test -f "$dir/.env" || exit 1
                if [[ $action == rollback ]]; then
                    [[ -s "$last/.env" && -s "$last/docker-compose.yml" && -s "$last/image.id" ]] || { echo "No complete previous deployment" >&2; exit 1; }
                    previous_id="$(<"$last/image.id")"
                    [[ $previous_id =~ ^sha256:[a-f0-9]{64}$ && $previous_id == "${ARMILORE_ROLLBACK_IMAGE:?}" ]] || { echo "Previous image changed" >&2; exit 1; }
                    cp "$file" "$compose_backup"
                    backed_compose=1
                    cp "$last/docker-compose.yml" "$file"
                    cp "$last/.env" "$next"
                else
                    if [[ -n $template ]]; then
                        test -s "$template"
                        cp "$file" "$compose_backup"
                        backed_compose=1
                        cp "$template" "$file"
                    fi
                    cp "$dir/.env" "$next"
                    tag="${ARG_TAG:?}"
                    [[ $tag =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]{0,100}$ ]] || exit 2
                    sed -i "s|^APP_IMAGE_TAG=.*|APP_IMAGE_TAG=$tag|" "$next"
                fi
                if [[ $action == rollback ]]; then
                    if [[ -f "$last/docker-compose.override.yml" ]]; then
                        cp -p "$last/docker-compose.override.yml" "$override_next"
                    else
                        rm -f "$override_next"
                    fi
                elif [[ -f $override ]]; then
                    # The new release supplies the base image. A deployment hook
                    # may replace it with a new local layer after the pull.
                    cp -p "$override" "$override_next"
                    _clear_compose_image "$override_next" "$cname"
                fi
            fi

            if [[ $action == install || $action == reconfigure ]]; then
                # Compose must be able to resolve absolute mounts outside the panel as well.
                printf 'ARMILORE_ROOT=%s\nARMILORE_INSTANCE_NAME=%s\nARMILORE_CONTAINER_NAME=%s\n' \
                    "$ARMILORE_ROOT" "$inst" "$cname" >> "$next"
            fi
            wanted="$(sed -n 's/^APP_IMAGE_TAG=//p' "$next")"
            [[ $wanted =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,127}$ ]] || { echo "Missing or invalid image tag" >&2; exit 1; }
            if [[ $action == rebuild && $(sed -n 's/^APP_IMAGE_TAG=//p' "$snapshot/.env") != "${ARMILORE_REBUILD_TAG:?}" ]]; then
                echo 'The deployment tag changed. Review the rebuild again.' >&2
                exit 1
            fi
            if (( release_rebuild )) && [[ $wanted != "$ARG_TAG" || $missing == 1 ]]; then
                echo 'Expected a deployed instance and a reviewed release' >&2
                exit 1
            fi
            local keep_id=''
            if [[ $action == reconfigure && ${ARMILORE_PULL_IMAGE:-0} == 1 ]]; then
                # Warm the requested base image before pinning the current
                # deployment below. A settings change is not a release update.
                "${candidate[@]}" --env-file "$next" config -q
                "${candidate[@]}" --env-file "$next" pull
            fi
            if [[ $action == rollback ]]; then
                [[ $wanted == "${ARMILORE_ROLLBACK_TAG:?}" ]] || { echo "Previous tag changed" >&2; exit 1; }
                if ! docker image inspect "$previous_id" >/dev/null 2>&1; then
                    [[ -s "$last/image.digest" ]] || { echo "Previous image unavailable" >&2; exit 1; }
                    local digest
                    digest="$(<"$last/image.digest")"
                    [[ $digest =~ ^[a-z0-9][a-z0-9./:_-]*@sha256:[0-9a-f]{64}$ ]] || exit 1
                    docker image pull "$digest"
                    [[ $(docker image inspect --format '{{.Id}}' "$digest") == "$previous_id" ]] || { echo "Previous image ID mismatch" >&2; exit 1; }
                fi
                local original
                original="$("${candidate[@]}" --env-file "$next" config --images)"
                if [[ $original == *$'\n'* ]]; then
                    echo 'Expected one managed image for rollback' >&2
                    exit 1
                fi
                if [[ $(docker image inspect --format '{{.Id}}' "$original" 2>/dev/null || true) == "$previous_id" ]]; then
                    if [[ -f $override_next ]]; then _clear_compose_image "$override_next" "$cname"; fi
                else
                    _pin_compose_image "$override_next" "$service_name" "$previous_id" "$wanted$suffix"
                fi
            elif [[ $action == rebuild && $pull_flag == 0 && $missing == 0 ]] ||
                 [[ $action == reconfigure && $old_tag == "$wanted" ]]; then
                # The local tag can move even if this operation never pulls.
                keep_id="$old_image_id"
                local source_image
                source_image="$("${candidate[@]}" --env-file "$next" config --images)"
                [[ -n $source_image && $source_image != *$'\n'* ]] || { echo 'Expected one managed image' >&2; exit 1; }
                if [[ $action == reconfigure && -n $custom_compose && $source_image != "$old_image" &&
                      $old_image != armilore-restore/* ]] && ! grep -Fxq "    image: $old_image" "$override" 2>/dev/null; then
                    # Changing the repository in the editor is an explicit image change.
                    keep_id=''
                elif [[ $(docker image inspect --format '{{.Id}}' "$source_image" 2>/dev/null || true) != "$keep_id" ]]; then
                    _pin_compose_image "$override_next" "$service_name" "$keep_id" "$wanted$suffix"
                fi
            fi
            if [[ -f $override_next ]]; then
                if [[ $action == rebuild && $pull_flag == 1 ]]; then
                    _clear_compose_image "$override_next" "$cname"
                fi
                candidate+=(-f "$override_next")
            fi
            candidate+=(--env-file "$next")

            chmod 600 "$next"
            echo '[progress] 25'
            "${candidate[@]}" config -q
            if [[ $action != reconfigure && $action != rollback && $pull_flag != 0 ]]; then
                "${candidate[@]}" pull
            fi
            if [[ $action == install ]] && declare -F prepare_install >/dev/null; then
                prepare_install
            fi
            if declare -F prepare_deploy >/dev/null; then
                prepare_deploy
                "${candidate[@]}" config -q
            fi
            if [[ $action == rebuild ]]; then
                _check_rebuild_target "$current_name" "$project" "$reviewed" || { echo 'Deployment changed during preparation' >&2; exit 1; }
                for item in .env docker-compose.yml docker-compose.override.yml; do
                    if [[ $item == docker-compose.yml && -n $template ]]; then
                        cmp -s -- "$file" "$template" || { echo 'Deployment template changed during preparation' >&2; exit 1; }
                        continue
                    fi
                    if [[ -e $dir/$item || -e $snapshot/$item ]]; then
                        cmp -s -- "$dir/$item" "$snapshot/$item" || { echo "Deployment file changed during preparation: $item" >&2; exit 1; }
                    fi
                done
            fi
            if [[ -n $offline_id ]]; then
                _check_upgrade_target "$current_name" "$project" "$offline_id" || { echo 'Backup target changed during upgrade' >&2; exit 1; }
                for item in .env docker-compose.override.yml; do
                    cmp -s -- "$dir/$item" "$snapshot/$item" || { echo "Backup configuration changed: $item" >&2; exit 1; }
                done
                local expected_file="${template:-$snapshot/docker-compose.yml}"
                cmp -s -- "$file" "$expected_file" || { echo 'Backup template changed' >&2; exit 1; }
            fi
            echo '[progress] 70'
            changing=1
            local expected_running=true
            if (( stopped )); then
                expected_running=false
                "${candidate[@]}" up --no-start --force-recreate --pull never
            elif [[ $action == reconfigure || $action == rollback || $action == rebuild ]]; then
                "${candidate[@]}" up -d --wait --force-recreate --pull never
            else
                "${candidate[@]}" up -d --wait --pull never
            fi
            local observed observed_id
            observed_id="$(docker inspect --type container --format '{{.Image}}' "$cname")"
            if [[ $action == rollback && $observed_id != "$previous_id" ]] ||
               [[ -n $keep_id && $observed_id != "$keep_id" ]]; then
                echo '[verify] unexpected image ID' >&2
                exit 1
            fi
            if [[ $action == rebuild && $(docker inspect --type container --format '{{.Id}}' "$cname") == "$reviewed" ]]; then
                echo '[verify] container was not recreated' >&2
                exit 1
            fi
            observed="$(docker inspect --type container --format '{{.Config.Image}}' "$cname")"
            if [[ -z $wanted || ${observed##*:} != "$wanted$suffix" || $(docker inspect --type container --format '{{.State.Running}}' "$cname") != "$expected_running" ]]; then
                echo '[verify] failed' >&2
                exit 1
            fi
            if [[ $(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.project"}}' "$cname") != "$project" ]]; then
                echo '[verify] unexpected project owner' >&2
                exit 1
            fi
            if (( stopped )); then
                state="$(docker inspect --type container --format '{{.State.Status}}' "$cname")"
                [[ $state == created || $state == exited ]] || { echo '[verify] container did not stay stopped' >&2; exit 1; }
                echo '[verify] stopped'
            else
                if declare -F verify_deploy >/dev/null; then
                    verify_deploy
                fi
                echo '[verify] running'
            fi
            # Do not interrupt the sequence of local renames once verification
            # has succeeded. Normal write failures still enter the EXIT trap.
            trap '' TERM INT
            if [[ $action == rebuild && $release_rebuild == 0 ]]; then
                # Same-release rebuilds keep the active .env and base YAML.
                # Only an image pin can require a new override.
                if [[ -f $override_next ]] && ! cmp -s -- "$override_next" "$snapshot/docker-compose.override.yml"; then
                    mv "$override_next" "$override"
                fi
            elif [[ -f $override_next ]]; then
                mv "$override_next" "$override"
            elif [[ $action == install || $action == reconfigure || $action == rollback ]]; then
                rm -f "$override"
            fi
            if [[ $action != rebuild || $release_rebuild == 1 ]]; then mv "$next" "$dir/.env"; fi
            # A local rebuild or a pull that returned the same image must not
            # overwrite the previous deployment with an identical copy.
            if [[ -n $snapshot && $missing == 0 && $record_history == 1 && ( $action != rebuild || $release_rebuild == 1 || $observed_id != "$old_image_id" ) ]]; then
                if [[ -d $last ]]; then
                    old_snapshot="$(mktemp -d "$dir/.armilore-replaced-XXXXXXXX")"
                    rmdir "$old_snapshot"
                    mv "$last" "$old_snapshot"
                fi
                mv "$snapshot" "$last"
                snapshot=''
            fi
            changing=0
            if [[ -n $old_snapshot && -d $old_snapshot ]]; then
                _remove_compose_history "$old_snapshot" || echo '[warning] old configuration retained'
            fi
            rm -f "$compose_backup" "$dir/.env.previous" || echo "[warning] old metadata retained" >&2
            if [[ $action == upgrade && ${ARMILORE_DELETE_IMAGE:-0} == 1 && -n $old_image_id && -n $old_image && $old_image != "$observed" ]]; then
                local old_tag_id
                old_tag_id="$(docker image inspect --format '{{.Id}}' "$old_image" 2>/dev/null || true)"
                if [[ $old_tag_id == "$old_image_id" && -s "$last/image.digest" ]]; then
                    docker image rm "$old_image" || echo '[warning] previous image retained (in use)' >&2
                else
                    echo "[warning] previous image retained for verified recovery" >&2
                fi
            fi
            echo '[progress] 100' ;;
        start)
            if [[ -f $override ]] && grep -q '^    image: ' "$override"; then
                "${compose[@]}" up -d --wait --pull never
            else
                "${compose[@]}" up -d --wait
            fi ;;
        stop) "${compose[@]}" stop ;;
        restart) "${compose[@]}" restart ;;
        logs) "${compose[@]}" logs --tail 250 ;;
        uninstall)
            local force="${ARMILORE_FORCE_DELETE:-0}"
            local del_image="${ARMILORE_DELETE_IMAGE:-0}"
            local del_data="${ARMILORE_DELETE_DATA:-0}"
            local down_args=(down --remove-orphans)
            if [[ $del_image == 1 ]]; then
                down_args+=(--rmi all)
            fi
            if [[ $force == 1 ]]; then
                if ! "${compose[@]}" "${down_args[@]}"; then
                    docker info >/dev/null || exit 1
                    remaining="$(docker ps -aq --filter "label=com.docker.compose.project=$project")" || exit 1
                    if [[ -n $remaining ]]; then echo 'Project still has containers; data retained' >&2; exit 1; fi
                fi
            else
                "${compose[@]}" "${down_args[@]}"
            fi
            if [[ $del_data == 1 ]]; then
                [[ -n ${ARMILORE_DOCKER_APPS_DIR:-} && $dir == "$ARMILORE_DOCKER_APPS_DIR/$inst" ]] || exit 1
                rm -rf -- "$dir"
                echo "Container and persistent host directories removed ($dir)"
            else
                [[ -f $file ]] && mv "$file" "$dir/docker-compose.uninstalled.yml"
                rm -f "$dir/.env.previous" "$override"
                echo "Container removed; persistent host directories preserved under $dir"
            fi ;;
        *) exit 2 ;;
    esac
)
