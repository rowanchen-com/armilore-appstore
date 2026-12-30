#!/usr/bin/env bash
# Native service contract. Data, operator configuration and runtime files have separate lifetimes.
source ../shared/scripts/deploy.sh
source ../shared/scripts/build.sh

service_dir="$ARMILORE_SERVER_DIR/$product"
runtime="$service_dir/runtime"
data="$service_dir/data"
conf="$service_dir/conf"
unit="armilore-$product.service"
account="armilore-${product}"
unit_file="/etc/systemd/system/$unit"
port_file="$conf/port"

service_directories() {
    getent group "$account" >/dev/null || groupadd --system "$account"
    id "$account" >/dev/null 2>&1 || useradd --system --gid "$account" --no-create-home \
        --home-dir "$data" --shell /usr/sbin/nologin "$account"
    [[ $(id -u "$account") != 0 ]]
    install -d -m 0755 "$service_dir"
    install -d -o root -g "$account" -m 0750 "$conf"
    install -d -o "$account" -g "$account" -m 0700 "$data" "$service_dir/logs" "$service_dir/run"
}

service_unit() {
    local cmd="$1"
    cat > "$unit_file" <<EOF
[Unit]
Description=Armilore $product
After=network.target

[Service]
Type=simple
User=$account
Group=$account
WorkingDirectory=$service_dir
Environment=HOME=$data
${unit_environment:-}
ExecStart=$cmd
Restart=on-failure
RestartSec=5
TimeoutStopSec=180
LimitNOFILE=65535
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ReadWritePaths=$data $service_dir/logs $service_dir/run
StandardOutput=append:$service_dir/logs/service.log
StandardError=inherit

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 "$unit_file"
    systemctl daemon-reload
}

service_version() {
    [[ -s $service_dir/VERSION ]] && cat "$service_dir/VERSION"
}

service_status() {
    local state=stopped
    if [[ ! -s $service_dir/VERSION || ! -x $runtime/$executable ]]; then echo absent; return; fi
    if systemctl is-active --quiet "$unit"; then state=running; fi
    printf '%s\t%s\n' "$state" "$(service_version)"
}

service_ready() {
    local i deadline=$((SECONDS+180))
    for ((i=0; i<120 && SECONDS<deadline; i++)); do
        if systemctl is-active --quiet "$unit" && runtime_ready; then return 0; fi
        sleep 1
    done
    echo "Readiness check failed for $unit. Inspect $service_dir/logs/service.log" >&2
    return 1
}

service_deploy() (
    local mode="$1" ver="${ARMILORE_APP_VERSION:?}" old arch stage bundle port path existing=0
    [[ $ver =~ ^[0-9]+(\.[0-9]+){1,3}$ && -f versions/$ver/data.yml ]] || exit 2
    arch="$(armilore_arch)"
    for path in "$service_dir" "$data" "$runtime" "$conf" "$unit_file"; do
        [[ ! -L $path ]] || { echo "Refusing managed symlink: $path" >&2; exit 2; }
    done
    if [[ -e $service_dir/VERSION ]]; then
        old="$(service_version)"
        [[ $mode == upgrade && -x $runtime/$executable ]] || { echo 'Use upgrade for an installed service' >&2; exit 1; }
        [[ ${old%%.*} == "${ver%%.*}" && $(printf '%s\n' "$ver" "$old" | sort -V | head -1) == "$old" ]] || {
            echo "Downgrades and major version changes require an explicit data migration ($old -> $ver)" >&2; exit 2; }
        existing=1
    else
        [[ $mode == install && ! -e $unit_file && ! -e $runtime ]] || { echo 'Inconsistent service state' >&2; exit 1; }
        if [[ -s $service_dir/RETAINED ]]; then
            [[ $(<"$service_dir/RETAINED") == "$ver" && -s $port_file ]] || { echo 'Reinstall the retained version before upgrading' >&2; exit 2; }
            existing=1
        elif [[ ( -d $data && -n $(ls -A "$data") ) || ( -d $conf && -n $(ls -A "$conf") ) ]]; then
            echo 'Untracked data found. Back up and recover it before installing.' >&2
            exit 1
        fi
    fi
    if (( existing )); then port="$(<"$port_file")"; else port="${ARG_PORT:-$default_port}"; fi
    [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || exit 2
    if (( !existing )) && command -v ss >/dev/null && [[ -n $(ss -H -ltn "sport = :$port") ]]; then
        echo "TCP port $port is already in use. Choose another port." >&2
        exit 2
    fi
    runtime_preflight "$mode"
    mkdir -p "$ARMILORE_TMP_DIR"
    stage="$(mktemp -d "$ARMILORE_TMP_DIR/$product-stage-XXXXXXXX")"
    bundle="$stage/archive"
    trap 'rm -rf -- "${stage:?}"' EXIT
    mkdir "$stage/runtime"
    echo '[progress] 10'
    runtime_stage
    [[ -x $stage/runtime/$executable ]] || { echo "Missing $executable" >&2; exit 1; }
    echo "$ver" > "$stage/VERSION"
    echo '[progress] 55'
    service_directories
    deployment_begin "$service_dir" "$unit" conf
    if [[ $mode == upgrade ]]; then
        deployment_checkpoint
    elif (( existing )); then
        deployment_checkpoint
        deployment_keep_stopped=0
    fi
    if (( !existing )); then deployment_fresh=1; fi
    deployment_swap runtime VERSION
    if (( !existing )); then
        printf '%s\n' "$port" > "$port_file"
        runtime_init
    fi
    runtime_configure
    echo '[progress] 80'
    deployment_start "$mode"
    if (( !deployment_keep_stopped )); then service_ready; fi
    if (( !existing )) && declare -F runtime_first_start >/dev/null; then runtime_first_start; fi
    deployment_commit "$ver"
    rm -f -- "$service_dir/RETAINED"
)

service_action() {
    local action="$1"
    case "$action" in
        detect) service_status ;;
        install|upgrade) service_deploy "$action" ;;
        restart|start)
            systemctl "$action" "$unit"
            service_ready ;;
        stop) systemctl stop "$unit" ;;
        logs) tail -n 200 "$service_dir/logs/service.log" ;;
        info)
            service_status
            du -sh "$data"
            systemctl show "$unit" -p MemoryCurrent -p CPUUsageNSec -p TasksCurrent -p ActiveEnterTimestamp ;;
        uninstall)
            [[ -s $service_dir/VERSION && -f $unit_file ]] || exit 2
            systemctl disable --now "$unit"
            if systemctl is-active --quiet "$unit"; then exit 1; fi
            rm -f -- "$unit_file"
            systemctl daemon-reload
            mv "$service_dir/VERSION" "$service_dir/RETAINED"
            rm -rf -- "${service_dir:?}/runtime"
            echo "Data and configuration retained in $service_dir" ;;
        *) runtime_action "$action" ;;
    esac
}

source_stage() {
    host_compile "$product" "$ver" "$bundle" "$arch"
    tar --no-same-owner -xzf "$bundle" -C "$stage/runtime"
    [[ $(<"$stage/runtime/VERSION") == "$ver" ]]
}

# Take an offline, consistent archive of the complete persistent tree, including AOF segments.
# Only root-owned, complete archives from this product are eligible for restoration.
service_backup() (
    local state
    state="$(deployment_state "$unit")"
    if [[ $state == active ]]; then
        trap 'trap "" TERM INT; systemctl start "$unit" && service_ready || exit 1' EXIT
        trap 'exit 143' TERM INT
        deployment_stop "$unit"
    fi
    deployment_archive "$service_dir" "$product"
)

service_restore() (
    local name="${ARG_ARCHIVE:?}" file stage bundle ver path device port
    for path in "$service_dir" "$data" "$conf" "$runtime" "$unit_file"; do
        [[ ! -L $path && -e $path ]] || { echo "Invalid installation path: $path" >&2; exit 2; }
    done
    device="$(stat -c %d "$service_dir")"
    for path in "$data" "$conf"; do
        [[ -d $path && $(stat -c %d "$path") == "$device" ]] || {
            echo "Restore requires local data and configuration directories" >&2; exit 2; }
    done
    [[ $name =~ ^$product-[0-9]{8}-[0-9]{6}-[0-9]{9}\.tar\.gz$ ]] || exit 2
    file="$backup_dir/$name"
    verify_backup "$file" required
    ver="$(service_version)"
    [[ -n $ver && $(tar -xOzf "$file" VERSION) == "$ver" ]] || {
        echo 'Restore requires the matching service version.' >&2; exit 2; }
    tar -tzf "$file" | awk '/(^|\/)\.\.(\/|$)/ || !/^(VERSION$|data\/|conf\/)/ {exit 1}'
    tar -tvzf "$file" | awk '!/^[-dl]/ {exit 1}'
    stage="$(mktemp -d "$service_dir/.restore-XXXXXXXX")"
    bundle="$stage/archive"
    trap 'rm -rf -- "${stage:?}"' EXIT
    tar -xzf "$file" -C "$stage" --no-same-owner --same-permissions
    [[ -d $stage/data && -d $stage/conf && ! -L $stage/data && ! -L $stage/conf ]]
    deployment_validate_links "$stage" "$service_dir"
    [[ -s $stage/conf/port ]]
    port="$(<"$stage/conf/port")"
    [[ $port =~ ^[1-9][0-9]{0,4}$ ]] && (( port <= 65535 )) || exit 2
    [[ $port == "$(<"$port_file")" ]] || { echo "Restore requires the same service port" >&2; exit 2; }
    chown -hR "$account:$account" "$stage/data"
    chgrp -hR "$account" "$stage/conf"
    deployment_begin "$service_dir" "$unit" conf restore
    deployment_checkpoint
    mv -T -- "$stage/data" "$data"
    mv -T -- "$stage/conf" "$conf"
    runtime_configure
    deployment_start upgrade
    if (( !deployment_keep_stopped )); then service_ready; fi
    deployment_commit "$ver"
)
