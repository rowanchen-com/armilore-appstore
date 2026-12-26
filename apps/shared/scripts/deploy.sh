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

deployment_start() {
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
    if [[ ${output%%$'\t'*} != running ]]; then
        echo '[verify] failed' >&2
        return 1
    fi
    deployment_ok=1
    echo '[verify] running'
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
            if [[ ! -f $deployment_backup/unit ]]; then systemctl disable "$deployment_unit"; fi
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
        if (( deployment_active && deployment_started )); then systemctl restart "$deployment_unit" || failed=1; fi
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
