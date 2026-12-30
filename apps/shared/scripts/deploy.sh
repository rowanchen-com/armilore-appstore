#!/usr/bin/env bash
# Use in a subshell so the EXIT trap is scoped to one install or upgrade.
# Only replace data in a stopped service during an explicit restore.
# Transitional states and unavailable systemd must never look like a clean stop.
deployment_state() {
    local state
    state="$(systemctl show --property=ActiveState --value "$1")" || return 1
    case "$state" in
        active|inactive|failed) printf '%s\n' "$state" ;;
        *) echo "Wait for $1 to finish changing state ($state)" >&2; return 1 ;;
    esac
}

deployment_stop() {
    local state
    systemctl stop "$1" || return 1
    state="$(deployment_state "$1")" || return 1
    [[ $state == inactive ]] || { echo "Cannot confirm $1 has stopped" >&2; return 1; }
}

deployment_remove_unit() {
    local unit="$1" file="/etc/systemd/system/$1" state
    if [[ -e $file ]]; then
        deployment_stop "$unit"
        systemctl disable "$unit"
        rm -f -- "$file"
        systemctl daemon-reload
    else
        state="$(deployment_state "$unit")"
        [[ $state == inactive ]] || { echo "Cannot confirm $unit has stopped" >&2; return 1; }
    fi
}

deployment_begin() {
    deployment_dir="$1"
    deployment_unit="$2"
    deployment_config="$3"
    deployment_replace=0
    if [[ ${4:-} == restore ]]; then deployment_replace=1; fi
    deployment_unit_file="/etc/systemd/system/$deployment_unit"
    deployment_stage="$stage"
    deployment_bundle="$bundle"
    deployment_backup="$(mktemp -d "$deployment_dir/.previous-XXXXXXXX")"
    chmod 700 "$deployment_backup"
    deployment_active=0
    deployment_data_saved=0
    deployment_fresh=0
    deployment_auth=""
    deployment_keep_stopped=0
    deployment_enabled=0
    if systemctl is-enabled --quiet "$deployment_unit"; then deployment_enabled=1; fi
    deployment_started=0
    deployment_enabling=0
    deployment_changed=0
    deployment_ok=0
    deployment_replaced=()
    deployment_added=()
    trap deployment_finish EXIT
    trap 'exit 143' TERM INT
    if [[ -f $deployment_unit_file ]]; then
        local state
        state="$(deployment_state "$deployment_unit")"
        if [[ $state == active ]]; then deployment_active=1; fi
        cp -a "$deployment_unit_file" "$deployment_backup/unit"
    fi
    if [[ ${4:-} == upgrade ]] && (( !deployment_active )); then
        deployment_keep_stopped=1
    fi
    if (( !deployment_replace )) && [[ -d $deployment_dir/$deployment_config ]]; then
        cp -a "$deployment_dir/$deployment_config" "$deployment_backup/config"
    fi
    deployment_changed=1
}

deployment_swap() {
    local item
    for item in "$@"; do
        [[ -e $deployment_stage/$item ]] || continue
        # Bash delivers a pending TERM immediately after mv. Register the
        # item first and let the backup's existence prove the rename finished.
        if [[ -e $deployment_dir/$item || -L $deployment_dir/$item ]]; then
            deployment_replaced+=("$item")
            mv -T -- "$deployment_dir/$item" "$deployment_backup/$item"
        else
            deployment_added+=("$item")
        fi
        cp -aT -- "$deployment_stage/$item" "$deployment_dir/$item"
    done
}

# ClickHouse uses internal data/ -> store/ links. Keep the link, never
# follow it into a backup, and reject targets outside this service's data.
deployment_validate_links() {
    local base="$1" final="$2" link target resolved
    local links
    links="$(find "$base/data" "$base/conf" -type l -printf x)"
    [[ -n $links ]] || return 0
    while IFS= read -r -d '' link; do
        [[ $link == "$base/data/"* ]] || return 1
        target="$(readlink -- "$link")"
        if [[ $target == /* ]]; then
            [[ $target == "$final/data/"* ]] || return 1
            target="$base/data/${target#"$final/data/"}"
        else
            target="${link%/*}/$target"
        fi
        resolved="$(realpath -ms -- "$target")" || return 1
        [[ $resolved == "$base/data/"* ]] || return 1
    done < <(find "$base/data" "$base/conf" -type l -print0)
}

deployment_archive() (
    local base="$1" product="$2" dest
    local -a parts=(data conf VERSION)
    [[ ! -e $base/.my.cnf ]] || parts+=(.my.cnf)
    prepare_backup
    dest="$backup_dir/$product-$stamp.tar.gz"
    trap 'rm -f -- "$dest.part" "$dest.sha256.part"' EXIT
    deployment_validate_links "$base" "$base"
    tar --hard-dereference -czf "$dest.part" -C "$base" "${parts[@]}"
    tar -tvzf "$dest.part" | awk '!/^[-dl]/ {exit 1}'
    publish_backup "$dest"
)

# Stop only after the replacement is staged. Never try to use an older binary
# with a data directory already migrated by a newer database server.
deployment_checkpoint() {
    local data="$deployment_dir/data" need free state
    [[ -d $data && ! -L $data ]] || return 1
    if (( !deployment_replace )); then
        need="$(du -sm "$data" | awk '{print $1}')"
        free="$(df -Pm "$deployment_backup" | awk 'NR==2 {print $4}')"
        (( free > need + 256 )) || { echo "Not enough space for an offline data snapshot" >&2; return 1; }
    fi
    if (( deployment_active )); then
        deployment_started=1
        deployment_stop "$deployment_unit"
    else
        deployment_keep_stopped=1
        if [[ -e $deployment_unit_file ]]; then
            state="$(deployment_state "$deployment_unit")"
            [[ $state != active ]] || { echo 'Service started during the operation' >&2; return 1; }
        fi
    fi
    echo '[progress] 65'
    if [[ ${ARMILORE_BACKUP:-0} == 1 && -s $deployment_dir/VERSION ]]; then
        deployment_archive "$deployment_dir" "${deployment_dir##*/}"
    fi
    if (( deployment_replace )); then
        # Stage and recovery directories live next to the original data. Do not
        # make a second full copy while the service is offline.
        mv -T -- "$data" "$deployment_backup/data"
        mv -T -- "$deployment_dir/$deployment_config" "$deployment_backup/config"
    else
        cp -a --reflink=auto "$data" "$deployment_backup/data"
        deployment_data_saved=1
    fi
}

deployment_start() {
    if (( deployment_keep_stopped )); then return 0; fi
    deployment_started=1
    if [[ $1 == install ]]; then
        deployment_enabling=1
        systemctl enable --now "$deployment_unit"
    else
        systemctl restart "$deployment_unit"
    fi
    systemctl is-active --quiet "$deployment_unit"
}

# Keep the old files until the deployment's own detect hook confirms readiness.
deployment_commit() {
    local output status release expected=running version="${1:?missing target version}"
    output="$(ARMILORE_APP_VERSION="$version" bash ./run.sh detect)"
    status="${output%%$'\t'*}"
    release="${output#*$'\t'}"
    release="${release%%$'\t'*}"
    if (( deployment_keep_stopped )); then expected=stopped; fi
    if [[ $status != "$expected" || $release != "$version" ]]; then
        echo "[verify] expected $expected $version, observed $status $release" >&2
        return 1
    fi
    trap '' TERM INT
    deployment_ok=1
    echo "[verify] $expected $version"
    echo '[progress] 100'
}

deployment_finish() {
    local rc=$? item failed=0
    trap - EXIT
    trap '' TERM INT
    set +e
    if (( !deployment_ok && deployment_changed )); then
        echo '[rollback] started'
        echo "Restoring previous $deployment_unit deployment" >&2
        if (( deployment_started )); then
            if ! deployment_stop "$deployment_unit"; then
                echo '[rollback] failed'
                echo "Cannot stop service. Recovery files preserved at $deployment_backup" >&2
                exit 1
            fi
            if (( deployment_enabling && !deployment_enabled )); then
                systemctl disable "$deployment_unit" || failed=1
            fi
        fi
        if (( deployment_fresh )); then
            [[ -z $deployment_auth ]] || rm -f -- "$deployment_auth" || failed=1
            mv "$deployment_dir/data" "$deployment_backup/incomplete-data" || failed=1
        fi
        if (( deployment_data_saved )) || { (( deployment_replace )) && [[ -d $deployment_backup/data ]]; }; then
            if { [[ -e $deployment_dir/data ]] && ! mv -T -- "$deployment_dir/data" "$deployment_backup/failed-data"; } ||
                ! mv -T -- "$deployment_backup/data" "$deployment_dir/data"; then
                echo '[rollback] failed'
                echo "Cannot restore data. Recovery files preserved at $deployment_backup" >&2
                exit 1
            fi
        fi
        for item in "${deployment_added[@]}"; do
            if [[ -e $deployment_dir/$item || -L $deployment_dir/$item ]]; then
                mv -T -- "$deployment_dir/$item" "$deployment_backup/failed-$item" || failed=1
            fi
        done
        for item in "${deployment_replaced[@]}"; do
            [[ -e $deployment_backup/$item || -L $deployment_backup/$item ]] || continue
            if [[ -e $deployment_dir/$item || -L $deployment_dir/$item ]]; then
                mv -T -- "$deployment_dir/$item" "$deployment_backup/failed-$item" || { failed=1; continue; }
            fi
            mv -T -- "$deployment_backup/$item" "$deployment_dir/$item" || failed=1
        done
        if (( !deployment_replace )) || [[ -d $deployment_backup/config ]]; then
            if [[ -d $deployment_dir/$deployment_config ]]; then
                mv -T -- "$deployment_dir/$deployment_config" "$deployment_backup/failed-config" || failed=1
            fi
            if [[ -d $deployment_backup/config ]]; then
                mv -T -- "$deployment_backup/config" "$deployment_dir/$deployment_config" || failed=1
            fi
        fi
        if [[ -f $deployment_backup/unit ]]; then
            cp -a "$deployment_backup/unit" "$deployment_unit_file" || failed=1
        else
            rm -f "$deployment_unit_file" || failed=1
        fi
        systemctl daemon-reload || failed=1
        if (( !failed && deployment_active && deployment_started )); then
            systemctl restart "$deployment_unit" && systemctl is-active --quiet "$deployment_unit" || failed=1
        fi
        if (( failed )); then echo '[rollback] failed'; else echo '[rollback] restored'; fi
        if (( rc == 0 )); then rc=1; fi
    fi
    if (( failed )); then
        echo "Recovery incomplete. Preserved files at $deployment_backup" >&2
    else
        rm -rf -- "${deployment_backup:?}"
    fi
    rm -rf -- "${deployment_stage:?}"
    rm -f -- "${deployment_bundle:?}"
    exit "$rc"
}
