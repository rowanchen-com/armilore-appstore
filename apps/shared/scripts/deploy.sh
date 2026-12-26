#!/usr/bin/env bash
# Use in a subshell so the EXIT trap is scoped to one install or upgrade.
# Never move log, run, data or document-root directories.
deployment_begin() {
    deployment_dir="$1"
    deployment_unit="$2"
    deployment_config="$3"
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
    deployment_changed=0
    deployment_ok=0
    deployment_moved=()
    trap deployment_finish EXIT
    trap 'exit 143' TERM INT
    if systemctl is-active --quiet "$deployment_unit"; then deployment_active=1; fi
    if [[ -f $deployment_unit_file ]]; then cp -a "$deployment_unit_file" "$deployment_backup/unit"; fi
    if [[ -d $deployment_dir/$deployment_config ]]; then
        cp -a "$deployment_dir/$deployment_config" "$deployment_backup/config"
    fi
    deployment_changed=1
}

deployment_swap() {
    local item
    for item in "$@"; do
        [[ -e $deployment_stage/$item ]] || continue
        if [[ -e $deployment_dir/$item ]]; then
            mv "$deployment_dir/$item" "$deployment_backup/$item"
        fi
        deployment_moved+=("$item")
        cp -a "$deployment_stage/$item" "$deployment_dir/$item"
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
    sha256sum < "$dest.part" | cut -d' ' -f1 > "$dest.sha256.part"
    mv "$dest.sha256.part" "$dest.sha256"
    mv "$dest.part" "$dest"
    echo "$dest"
)

# Stop only after the replacement is staged. Never try to use an older binary
# with a data directory already migrated by a newer database server.
deployment_checkpoint() {
    local data="$deployment_dir/data" need free
    [[ -d $data && ! -L $data ]] || return 1
    need="$(du -sm "$data" | awk '{print $1}')"
    free="$(df -Pm "$deployment_backup" | awk 'NR==2 {print $4}')"
    (( free > need + 256 )) || { echo "Not enough space for an offline data snapshot" >&2; return 1; }
    if (( deployment_active )); then
        deployment_started=1
        systemctl stop "$deployment_unit"
        if systemctl is-active --quiet "$deployment_unit"; then
            echo "Refusing to snapshot a running service" >&2
            return 1
        fi
    else
        deployment_keep_stopped=1
    fi
    echo '[progress] 65'
    cp -a --reflink=auto "$data" "$deployment_backup/data"
    deployment_data_saved=1
    if [[ ${ARMILORE_BACKUP:-0} == 1 && -s $deployment_dir/VERSION ]]; then
        deployment_archive "$deployment_dir" "${deployment_dir##*/}"
    fi
}

deployment_start() {
    if (( deployment_keep_stopped )); then return 0; fi
    deployment_started=1
    if [[ $1 == install ]]; then
        systemctl enable --now "$deployment_unit"
    else
        systemctl restart "$deployment_unit"
    fi
    systemctl is-active --quiet "$deployment_unit"
}

# Keep the old files until the deployment's own detect hook confirms readiness.
deployment_commit() {
    local output
    output="$(ARMILORE_VERIFY_VERSION="${1:-}" CHECK_UPDATES=0 bash ./run.sh detect)"
    local expected=running
    if (( deployment_keep_stopped )); then expected=stopped; fi
    if [[ ${output%%$'\t'*} != "$expected" ]]; then
        echo '[verify] failed' >&2
        return 1
    fi
    deployment_ok=1
    echo "[verify] $expected"
    echo '[progress] 100'
}

deployment_finish() {
    local rc=$? item failed=0
    trap - EXIT
    set +e
    if (( !deployment_ok && deployment_changed )); then
        echo "Restoring previous $deployment_unit deployment" >&2
        if (( deployment_started )); then
            systemctl stop "$deployment_unit" || failed=1
            if (( !deployment_enabled )); then systemctl disable "$deployment_unit"; fi
            if systemctl is-active --quiet "$deployment_unit"; then
                echo "Cannot stop service. Recovery files preserved at $deployment_backup" >&2
                exit 1
            fi
        fi
        if (( deployment_fresh )); then
            [[ -z $deployment_auth ]] || rm -f -- "$deployment_auth" || failed=1
            mv "$deployment_dir/data" "$deployment_backup/incomplete-data" || failed=1
        fi
        if (( deployment_data_saved )); then
            if { [[ -e $deployment_dir/data ]] && ! mv "$deployment_dir/data" "$deployment_backup/failed-data"; } ||
                ! mv "$deployment_backup/data" "$deployment_dir/data"; then
                echo "Cannot restore data. Recovery files preserved at $deployment_backup" >&2
                exit 1
            fi
        fi
        for item in "${deployment_moved[@]}"; do
            if [[ -e $deployment_dir/$item ]]; then
                mv "$deployment_dir/$item" "$deployment_backup/failed-$item" || { failed=1; continue; }
            fi
            if [[ -e $deployment_backup/$item ]]; then
                mv "$deployment_backup/$item" "$deployment_dir/$item" || failed=1
            fi
        done
        if [[ -d $deployment_dir/$deployment_config ]]; then
            mv "$deployment_dir/$deployment_config" "$deployment_backup/failed-config" || failed=1
        fi
        if [[ -d $deployment_backup/config ]]; then
            mv "$deployment_backup/config" "$deployment_dir/$deployment_config" || failed=1
        fi
        if [[ -f $deployment_backup/unit ]]; then
            cp -a "$deployment_backup/unit" "$deployment_unit_file" || failed=1
        else
            rm -f "$deployment_unit_file" || failed=1
        fi
        systemctl daemon-reload || failed=1
        if (( !failed && deployment_active && deployment_started )); then systemctl restart "$deployment_unit" || failed=1; fi
        if (( failed )); then echo '[rollback] failed' >&2; else echo '[rollback] restored'; fi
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
