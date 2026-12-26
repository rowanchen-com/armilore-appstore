#!/usr/bin/env bash
# Managed systemd units run trusted, pre-deployed applications as dynamic users.
project_runtime() (
    set -euo pipefail
    local op="$1" runtime="$2" package="$3"
    local root="$ARMILORE_SERVER_DIR/projects/$runtime"
    local prefix="armilore-project-$runtime-" folder=/etc/systemd/system
    local marker="# Managed by Armilore $runtime $ARMILORE_ROOT"
    local file name state entry port dir unit launch stage
    [[ $ARMILORE_ROOT =~ ^/[a-zA-Z0-9_./-]+$ && $ARMILORE_ROOT != *..* ]] || exit 2
    shopt -s nullglob
    case "$op" in
        inventory|uninstall)
            for file in "$folder/$prefix"*.service; do
                [[ -f $file && ! -L $file ]] || continue
                grep -Fxq "$marker" "$file" || continue
                if [[ $op == uninstall ]]; then
                    echo "Remove managed projects before uninstalling $runtime" >&2
                    exit 1
                fi
                unit="${file##*/}"
                name="${unit#"$prefix"}"
                name="${name%.service}"
                entry=$(sed -n 's/^# Entry=//p' "$file")
                port=$(sed -n 's/^Environment=PORT=//p' "$file")
                state=$(systemctl show "$unit" --property=ActiveState --value 2>/dev/null || true)
                [[ $state == active ]] && state=running
                [[ $state == inactive ]] && state=stopped
                printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$root/$name" "$entry" "$port" "${state:-unknown}"
            done
            if [[ $op == uninstall ]]; then native uninstall "$package" ""; fi
            exit 0 ;;
        project-*) ;;
        *) native "$op" "$package" ""; exit $? ;;
    esac
    name="${ARG_PROJECT:?}"
    [[ $name =~ ^[a-z][a-z0-9-]{0,15}$ ]] || exit 2
    dir="$root/$name"
    unit="$prefix$name.service"
    file="$folder/$unit"
    [[ ! -L $file && ! -L $root && ! -L $dir && ! -L "$ARMILORE_SERVER_DIR/projects" ]] || exit 2
    if [[ $op == project-prepare ]]; then
        mkdir -p -m 0755 -- "$root"
        mkdir -m 0755 -- "$dir"
        echo "$dir"
        exit 0
    fi
    if [[ -e $file ]]; then
        [[ -f $file ]] && grep -Fxq "$marker" "$file" || { echo "Unmanaged unit" >&2; exit 1; }
    elif [[ $op != project-deploy ]]; then
        echo "Project not registered" >&2
        exit 1
    fi
    case "$op" in
        project-start|project-stop|project-restart)
            systemctl "${op#project-}" "$unit" ;;
        project-logs) journalctl --no-pager -u "$unit" -n 250 ;;
        project-remove)
            systemctl disable --now "$unit"
            rm -- "$file"
            systemctl daemon-reload
            echo "Project files retained: $dir" ;;
        project-deploy)
            entry="${ARG_ENTRY:?}"
            port="${ARG_PORT:?}"
            [[ $entry =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,95}$ && $port =~ ^[1-9][0-9]{3,4}$ ]] || exit 2
            (( port >= 1024 && port <= 65535 )) || exit 2
            [[ -d $dir && -f "$dir/$entry" && ! -L "$dir/$entry" ]] || { echo "Missing regular entry file: $dir/$entry" >&2; exit 1; }
            case "$runtime" in
                node) launch="/usr/bin/node $dir/$entry" ;;
                python)
                    interpreter=/usr/bin/python3
                    if [[ -x "$dir/.venv/bin/python" ]]; then interpreter="$dir/.venv/bin/python"; fi
                    launch="$interpreter -u $dir/$entry" ;;
                golang) [[ -x "$dir/$entry" ]] || { echo 'Go executable requires +x' >&2; exit 1; }
                    launch="$dir/$entry" ;;
                *) exit 2 ;;
            esac
            stage="$(mktemp -d "$folder/.armilore-project-XXXXXXXX")"
            active=0
            enabled=0
            changed=0
            finish_project() {
                if (( changed )); then
                    systemctl stop "$unit" || true
                    if (( !enabled )); then systemctl disable "$unit" || true; fi
                    if [[ -f "$stage/original" ]]; then
                        mv -f -- "$stage/original" "$file" || return 1
                    else
                        rm -f -- "$file"
                    fi
                    systemctl daemon-reload
                    if (( active )); then systemctl start "$unit"; fi
                fi
                rm -f -- "$stage/original" "$stage/new"
                rmdir "$stage"
            }
            trap finish_project EXIT
            if [[ -e $file ]]; then
                cp -p -- "$file" "$stage/original"
                if systemctl is-active --quiet "$unit"; then active=1; fi
                if systemctl is-enabled --quiet "$unit"; then enabled=1; fi
            else
                if systemctl cat "$unit" >/dev/null 2>&1; then echo 'Unit already exists' >&2; exit 1; fi
            fi
            cat >"$stage/new" <<EOF
$marker
# Entry=$entry
[Unit]
Description=Armilore $runtime project $name
After=network.target
[Service]
Type=exec
DynamicUser=yes
User=ar-$runtime-$name
StateDirectory=armilore-$runtime-$name
StateDirectoryMode=0700
WorkingDirectory=$dir
Environment=PORT=$port
Environment=HOST=127.0.0.1
ExecStart=$launch
Restart=on-failure
RestartSec=5
NoNewPrivileges=true
PrivateTmp=true
PrivateDevices=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectControlGroups=true
CapabilityBoundingSet=
[Install]
WantedBy=multi-user.target
EOF
            chmod 0644 "$stage/new"
            changed=1
            mv -f -- "$stage/new" "$file"
            systemctl daemon-reload
            systemctl enable "$unit"
            systemctl restart "$unit"
            sleep 2
            systemctl is-active --quiet "$unit"
            changed=0
            echo "$unit · http://127.0.0.1:$port" ;;
        *) exit 2 ;;
    esac
)
