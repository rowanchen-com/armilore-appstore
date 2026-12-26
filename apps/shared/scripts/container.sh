#!/usr/bin/env bash
set -euo pipefail
ARMILORE_ROOT="${ARMILORE_ROOT:-/opt/armilore}"
ARMILORE_DOCKER_APPS_DIR="${ARMILORE_ROOT}/docker/apps"

# Generate optional docker-compose.override.yml for 1Panel-style container controls
# (custom container name, restart policy, CPU quota, memory limit) without mutating
# the upstream compose template.
_write_compose_override() {
    local override_file="$1" service_name="$2"
    local cname="${ARMILORE_CONTAINER_NAME:-}"
    local restart="${ARMILORE_RESTART_POLICY:-}"
    local cpu="${ARMILORE_CPU_LIMIT:-}"
    local mem="${ARMILORE_MEMORY_LIMIT:-}"

    if [[ -z $cname && -z $restart && -z $cpu && -z $mem ]]; then
        rm -f "$override_file"
        return 0
    fi

    {
        printf 'services:\n'
        printf '  %s:\n' "$service_name"
        [[ -n $cname ]] && printf '    container_name: %s\n' "$cname"
        [[ -n $restart ]] && printf '    restart: "%s"\n' "$restart"
        [[ -n $cpu ]] && printf '    cpus: %s\n' "$cpu"
        if [[ -n $mem ]]; then printf '    mem_limit: %s\n' "$mem"; fi
    } > "$override_file"
    chmod 600 "$override_file"
}

# A template on disk is not proof of deployment. Only inspect a managed container.
container_compose_app() (
    local action="$1" id="$2" template="$3" mounts_csv="$4" service_name="${5:-$2}"
    local inst="${ARMILORE_INSTANCE_NAME:-$id}"
    [[ $inst =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$ ]] || { echo 'Invalid instance name' >&2; exit 2; }
    local project="armilore-$inst" dir="$ARMILORE_DOCKER_APPS_DIR/$inst"
    local cname="${ARMILORE_CONTAINER_NAME:-$project}"
    [[ $cname =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ ]] || { echo 'Invalid container name' >&2; exit 2; }
    local current_name="${ARMILORE_CURRENT_NAME:-$cname}"
    if [[ $action == reconfigure && -z ${ARMILORE_CURRENT_NAME:-} ]]; then current_name="$project"; fi
    if [[ $action == rollback && -n ${ARMILORE_ROLLBACK_NAME:-} ]]; then cname="$ARMILORE_ROLLBACK_NAME"; fi
    [[ $cname =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ && $current_name =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$ ]] || exit 2
    export ARMILORE_CONTAINER_NAME="$cname"
    local file="$dir/docker-compose.yml" override="$dir/docker-compose.override.yml"
    local next="$dir/.env.next" override_next="$dir/docker-compose.override.next.yml"
    local compose_backup="$dir/docker-compose.prev.yml"
    local state image tag version update old_image='' old_image_id=''
    local last="$dir/.armilore-previous"
    local snapshot='' old_snapshot=''
    local item
    for item in "$dir/.env" "$dir/.env.previous" "$dir/.env.pending" "$compose_backup" "$last"; do
        [[ ! -L $item ]] || { echo 'Unexpected link in project state' >&2; exit 1; }
    done
    [[ ! -L "$dir" && ! -L "$file" && ! -L "$override" && ! -L "$next" && ! -L "$override_next" ]] || { echo 'Unexpected symlink in managed project' >&2; exit 1; }
    for item in "$last/.env" "$last/docker-compose.yml" "$last/docker-compose.override.yml"; do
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
            saved_cname="$(sed -n 's/^[[:space:]]*container_name:[[:space:]]*//p' "$override" | head -n1)"
            [[ -n $saved_cname ]] && cname="$saved_cname"
        fi
        if ! state="$(docker inspect --format '{{.State.Running}}' "$cname" 2>/dev/null)"; then
            docker info >/dev/null 2>&1 || { echo unknown; return; }
            echo absent
            return
        fi
        local owner
        owner="$(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.project"}}' "$cname")"
        [[ $owner == "$project" ]] || { echo unknown; return; }
        if [[ $state == true ]]; then state=running; else state=stopped; fi
        image="$(docker inspect --format '{{.Config.Image}}' "$cname")"
        version="${image##*:}"
        update=''
        if [[ ${CHECK_UPDATES:-} == 1 ]]; then
            tag="${APP_CATALOG_VERSION:-}"
            if [[ $version =~ ^[0-9]+(\.[0-9]+)*$ && -n $tag ]]; then
                if newer_version "$version" "$tag"; then update="$tag"; fi
            else
                printf '%s\t%s\t\tunknown\n' "$state" "$version"
                return
            fi
        fi
        printf '%s\t%s\t%s\n' "$state" "$version"
        return
    fi

    docker compose version >/dev/null
    umask 077
    case "$action" in
        install|upgrade|rollback|reconfigure)
            mkdir -p "$dir"
            local pull_flag="${ARMILORE_PULL_IMAGE:-1}"
            local custom_compose="${ARMILORE_CUSTOM_COMPOSE_FILE:-}"
            local created=0 changing=0 backed_compose=0
            local candidate=(docker compose -p "$project" --project-directory "$dir" -f "$file")
            if [[ $action != install ]]; then
                [[ -f $file && -f "$dir/.env" ]] || { echo 'Missing active deployment' >&2; exit 1; }
                snapshot="$(mktemp -d "$dir/.armilore-state-XXXXXXXX")"
                cp -p "$file" "$dir/.env" "$snapshot/"
                if [[ -f $override ]]; then cp -p "$override" "$snapshot/"; fi
                old_image="$(docker inspect --type container --format '{{.Config.Image}}' "$current_name" 2>/dev/null || true)"
                old_image_id="$(docker inspect --type container --format '{{.Image}}' "$current_name" 2>/dev/null || true)"
            fi

            cleanup() {
                local code=$?
                trap - EXIT
                set +e
                if (( code != 0 && changing )); then
                    if [[ $action == install ]]; then
                        if "${candidate[@]}" down; then echo '[rollback] restored'; else echo '[rollback] failed' >&2; fi
                    else
                        local restored=1
                        export ARMILORE_CONTAINER_NAME="$current_name"
                        cp -p "$snapshot/docker-compose.yml" "$file" || restored=0
                        cp -p "$snapshot/.env" "$dir/.env" || restored=0
                        if [[ -f "$snapshot/docker-compose.override.yml" ]]; then
                            cp -p "$snapshot/docker-compose.override.yml" "$override" || restored=0
                        else
                            rm -f "$override" || restored=0
                        fi
                        if (( restored )) && "${compose[@]}" up -d --wait --pull never; then
                            echo '[rollback] restored'
                        else
                            echo "[rollback] failed; prior configuration retained at $snapshot" >&2
                            snapshot=''
                        fi
                    fi
                fi
                if (( code != 0 )) && [[ -n $old_snapshot && -d $old_snapshot && ! -e $last ]]; then
                    mv "$old_snapshot" "$last" || echo "[rollback] retained history at $old_snapshot" >&2
                fi
                rm -f "$next" "$override_next" "$dir/.env.pending"
                if (( code != 0 && created )); then rm -f "$file" "$override"; fi
                if (( code != 0 && ! changing && backed_compose )) && [[ -f $compose_backup ]]; then
                    mv -f "$compose_backup" "$file"
                fi
                if [[ -n $snapshot && -d $snapshot ]]; then
                    rm -f -- "$snapshot/.env" "$snapshot/docker-compose.yml" "$snapshot/docker-compose.override.yml"
                    rmdir -- "$snapshot"
                fi
                exit "$code"
            }
            trap cleanup EXIT
            trap 'exit 143' TERM INT

            if [[ $action == install ]]; then
                docker info >/dev/null
                if [[ -e $file || -e $override ]]; then
                    echo "Existing Compose configuration in $dir; select a different instance name" >&2
                    exit 1
                fi
                if docker inspect "$cname" >/dev/null 2>&1; then
                    echo "Container $cname already exists" >&2
                    exit 1
                fi
                IFS=, read -ra mount_dirs <<< "$mounts_csv"
                for m in "${mount_dirs[@]}"; do
                    if [[ -n $m ]]; then mkdir -p "$dir/$m"; fi
                done
                if [[ -n $custom_compose && -f $custom_compose ]]; then
                    created=1
                    cp "$custom_compose" "$file"
                elif [[ ! -e $file ]]; then
                    created=1
                    cp "$template" "$file"
                fi
                write_env "$next"
                _write_compose_override "$override_next" "$service_name"
            elif [[ $action == reconfigure ]]; then
                test -f "$file" && test -f "$dir/.env" || exit 1
                if [[ -n $custom_compose && -f $custom_compose ]]; then
                    cp "$file" "$compose_backup"
                    backed_compose=1
                    cp "$custom_compose" "$file"
                fi
                write_env "$next"
                _write_compose_override "$override_next" "$service_name"
            else
                test -f "$file" && test -f "$dir/.env" || exit 1
                if [[ $action == rollback ]]; then
                    test -f "$dir/.env.previous" || { echo "No previous deployment" >&2; exit 1; }
                    cp "$dir/.env.previous" "$next"
                    if [[ -f "$last/docker-compose.yml" && -f "$last/.env" ]]; then
                        cp "$file" "$compose_backup"
                        backed_compose=1
                        cp "$last/docker-compose.yml" "$file"
                        cp "$last/.env" "$next"
                    fi
                else
                    if [[ ${ARMILORE_REFRESH_TEMPLATE:-0} == 1 ]]; then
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
                if [[ $action == rollback && -f "$last/docker-compose.yml" && -f "$last/.env" ]]; then
                    if [[ -f "$last/docker-compose.override.yml" ]]; then
                        cp -p "$last/docker-compose.override.yml" "$override_next"
                    else
                        rm -f "$override_next"
                    fi
                elif [[ -f $override ]]; then
                    cp "$override" "$override_next"
                fi
            fi

            if [[ -f $override_next ]]; then
                candidate+=(-f "$override_next")
            fi
            candidate+=(--env-file "$next")

            chmod 600 "$next"
            echo '[progress] 25'
            "${candidate[@]}" config -q
            if [[ $action == rollback ]]; then
                local rollback_image
                rollback_image="$("${candidate[@]}" config --images | head -n1)"
                if ! docker image inspect "$rollback_image" >/dev/null 2>&1; then
                    "${candidate[@]}" pull
                fi
            elif [[ $action != reconfigure && $pull_flag != 0 ]]; then
                "${candidate[@]}" pull
            fi
            echo '[progress] 70'
            changing=1
            if [[ $action == reconfigure ]]; then
                "${candidate[@]}" up -d --wait --force-recreate --pull never
            else
                "${candidate[@]}" up -d --wait --pull never
            fi
            local wanted observed
            wanted="$(sed -n 's/^APP_IMAGE_TAG=//p' "$next")"
            observed="$(docker inspect --format '{{.Config.Image}}' "$cname")"
            if [[ -z $wanted || ${observed##*:} != "$wanted" || $(docker inspect --format '{{.State.Running}}' "$cname") != true ]]; then
                echo '[verify] failed' >&2
                exit 1
            fi
            if [[ $(docker inspect --type container --format '{{index .Config.Labels "com.docker.compose.project"}}' "$cname") != "$project" ]]; then
                echo '[verify] unexpected project owner' >&2
                exit 1
            fi
            echo '[verify] running'
            if [[ $action != install ]]; then
                cp "$dir/.env" "$dir/.env.pending"
                mv "$dir/.env.pending" "$dir/.env.previous"
            else
                rm -f "$dir/.env.previous"
            fi
            mv "$next" "$dir/.env"
            if [[ -f $override_next ]]; then
                mv "$override_next" "$override"
            elif [[ $action == install || $action == reconfigure || $action == rollback ]]; then
                rm -f "$override"
            fi
            if [[ -n $snapshot ]]; then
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
                rm -f -- "$old_snapshot/.env" "$old_snapshot/docker-compose.yml" "$old_snapshot/docker-compose.override.yml" || true
                rmdir -- "$old_snapshot" || echo '[warning] old configuration retained'
            fi
            rm -f "$compose_backup"
            if [[ $action == upgrade && ${ARMILORE_DELETE_IMAGE:-0} == 1 && -n $old_image_id && -n $old_image && $old_image != "$observed" ]]; then
                local old_tag_id
                old_tag_id="$(docker image inspect --format '{{.Id}}' "$old_image" 2>/dev/null || true)"
                if [[ $old_tag_id == "$old_image_id" ]]; then
                    docker image rm "$old_image" || echo '[warning] previous image retained (in use)' >&2
                fi
            fi
            echo '[progress] 100' ;;
        rebuild)
            test -f "$file" && test -f "$dir/.env" || exit 1
            echo '[progress] 25'
            if [[ ${ARMILORE_PULL_IMAGE:-0} == 1 ]]; then
                "${compose[@]}" pull
            fi
            echo '[progress] 65'
            "${compose[@]}" up -d --wait --force-recreate --pull never
            echo '[progress] 100' ;;
        start) "${compose[@]}" up -d --wait ;;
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
