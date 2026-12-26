#!/usr/bin/env bash
source ../shared/scripts/deploy.sh
source ../shared/scripts/build.sh

SUPPORTED_VERSIONS=()
for manifest in versions/*/data.yml; do
    [[ -f $manifest ]] || continue
    version_dir="${manifest%/data.yml}"
    SUPPORTED_VERSIONS+=("${version_dir##*/}")
done
SCRIPT_DIR="$PWD"
PHP_BASE="${ARMILORE_SERVER_DIR}/php"

is_supported_ver() {
    local target="$1"
    for v in "${SUPPORTED_VERSIONS[@]}"; do
        [[ $v == "$target" ]] && return 0
    done
    return 1
}

if [[ -v ARG_VERSION ]]; then
    is_supported_ver "$ARG_VERSION" || { echo 'Unknown PHP series' >&2; exit 2; }
fi

php_dir()  { printf '%s/%s\n' "$PHP_BASE" "$1"; }
php_unit() { printf 'armilore-php%s-fpm.service\n' "$1"; }

php_fpm_cmd() {
    local ver="$1" dir
    shift
    dir="$(php_dir "$ver")"
    PHP_INI_SCAN_DIR="${dir}/etc/conf.d" "${dir}/sbin/php-fpm" -y "${dir}/etc/php-fpm.conf" -c "${dir}/etc/php.ini" "$@"
}

php_cli_cmd() {
    local ver="$1" dir
    shift
    dir="$(php_dir "$ver")"
    PHP_INI_SCAN_DIR="${dir}/etc/conf.d" "${dir}/bin/php" -c "${dir}/etc/php.ini" "$@"
}

relocate_prefix() {
    local ver="$1" dir default_prefix
    dir="$(php_dir "$ver")"
    default_prefix="/opt/armilore/server/php/${ver}"
    if [[ $dir != "$default_prefix" ]]; then
        for script in "${dir}/bin/php-config" "${dir}/bin/phpize"; do
            [[ -f $script ]] && sed -i "s|${default_prefix}|${dir}|g" "$script"
        done
    fi
}

write_php_configs() {
    local ver="$1" dir ext_dir tpl
    dir="$(php_dir "$ver")"
    mkdir -p "${dir}/etc/conf.d" "${dir}/etc/php-fpm.d" "${dir}/logs" "${dir}/run"
    chown -R www-data:www-data "${dir}/logs" "${dir}/run" 2>/dev/null || true

    ext_dir="$("${dir}/bin/php-config" --extension-dir 2>/dev/null || true)"
    if [[ ! -f "${dir}/etc/php.ini" ]]; then
        if [[ -f "${dir}/etc/php.ini-production" ]]; then
            cp "${dir}/etc/php.ini-production" "${dir}/etc/php.ini"
        else
            printf '; Managed by Armilore\n[PHP]\n' > "${dir}/etc/php.ini"
        fi
    fi

    # Keep extension_dir explicitly synchronized with relocated prefix
    if [[ -n $ext_dir ]]; then
        printf '; Auto-managed by Armilore\nextension_dir = "%s"\n' "$ext_dir" > "${dir}/etc/conf.d/00-armilore-paths.ini"
    fi

    # Enable bundled opcache if compiled as shared zend_extension
    if [[ -n $ext_dir && -f "${ext_dir}/opcache.so" && ! -f "${dir}/etc/conf.d/10-opcache.ini" ]]; then
        printf 'zend_extension=opcache.so\n' > "${dir}/etc/conf.d/10-opcache.ini"
    fi

    tpl="$SCRIPT_DIR/versions/${ver}/php.ini"
    if [[ -f $tpl && ! -f "${dir}/etc/conf.d/99-armilore.ini" ]]; then
        cp "$tpl" "${dir}/etc/conf.d/99-armilore.ini"
    fi

    if [[ ! -f "${dir}/etc/php-fpm.conf" ]]; then
        cat > "${dir}/etc/php-fpm.conf" <<EOF
[global]
pid = ${dir}/run/php-fpm.pid
error_log = ${dir}/logs/php-fpm.log
log_level = warning
daemonize = no
include = ${dir}/etc/php-fpm.d/*.conf
EOF
    fi

    if [[ ! -f "${dir}/etc/php-fpm.d/www.conf" ]]; then
        cat > "${dir}/etc/php-fpm.d/www.conf" <<EOF
[www]
user = www-data
group = www-data
listen = ${dir}/run/php-fpm.sock
listen.owner = www-data
listen.group = www-data
listen.mode = 0660

pm = dynamic
pm.max_children = 32
pm.start_servers = 4
pm.min_spare_servers = 2
pm.max_spare_servers = 8
pm.max_requests = 1000
request_slowlog_timeout = 10s
slowlog = ${dir}/logs/slow.log
catch_workers_output = yes
EOF
    fi
}

write_php_unit() {
    local ver="$1" dir unit
    dir="$(php_dir "$ver")"
    unit="$(php_unit "$ver")"
    cat > "/etc/systemd/system/${unit}" <<EOF
[Unit]
Description=Armilore Standalone PHP ${ver} FastCGI Process Manager
After=network.target

[Service]
Type=simple
Environment=PHP_INI_SCAN_DIR=${dir}/etc/conf.d
ExecStart=${dir}/sbin/php-fpm --nodaemonize --fpm-config ${dir}/etc/php-fpm.conf -c ${dir}/etc/php.ini
ExecReload=/bin/kill -USR2 \$MAINPID
RuntimeDirectoryMode=0755
LimitNOFILE=65535
Restart=on-failure
RestartSec=3s

[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload
}

link_default_cli() {
    local ver="$1" dir
    dir="$(php_dir "$ver")"
    test -x "${dir}/bin/php" || { echo "PHP ${ver} CLI not found at ${dir}/bin/php" >&2; exit 1; }
    # Like AcePanel, symlink ONLY /usr/local/bin/php when explicitly requested by the operator.
    armilore_symlink "${dir}/bin/php" "/usr/local/bin/php"
}

pie_install_list() {
    local ver="$1" csv="$2" dir ext_dir
    dir="$(php_dir "$ver")"
    ext_dir="$("${dir}/bin/php-config" --extension-dir)"
    mkdir -p "$ext_dir"
    armilore_ensure_pie
    armilore_ensure_build_tools

    IFS=, read -ra pkgs <<< "$csv"
    local index=0
    for pkg in "${pkgs[@]}"; do
        [[ -z $pkg ]] && continue
        echo "[progress] $((100 * index / ${#pkgs[@]}))"
        ((index+=1))
        echo "Installing PHP ${ver} extension via PIE: ${pkg}"

        local before after new_so
        before="$(find "$ext_dir" -maxdepth 1 -type f -name '*.so' -printf '%f\n' 2>/dev/null | sort)"
        if ! PHP_INI_SCAN_DIR="${dir}/etc/conf.d" "${dir}/bin/php" -c "${dir}/etc/php.ini" \
            "${ARMILORE_TOOLS_DIR}/pie" install --no-interaction --skip-enable-extension \
            --with-php-config="${dir}/bin/php-config" "$pkg"; then
            echo "${pkg} install_failed" >&2
            return 1
        fi
        after="$(find "$ext_dir" -maxdepth 1 -type f -name '*.so' -printf '%f\n' 2>/dev/null | sort)"
        new_so="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after"))"

        # If extension .so already existed (reinstall), derive stem from package name
        if [[ -z $new_so ]]; then
            local guess="${pkg#*/}"
            guess="${guess%%:*}"
            guess="${guess#php}"
            [[ -f "${ext_dir}/${guess}.so" ]] && new_so="${guess}.so"
        fi

        [[ -n $new_so ]] || { echo "PIE did not install a loadable module for $pkg" >&2; return 1; }
        while IFS= read -r so; do
            [[ -z $so ]] && continue
            local stem="${so%.so}"
            local directive="extension"
            [[ $stem == xdebug || $stem == opcache || $stem == *ioncube* ]] && directive="zend_extension"
            printf '; Installed via PIE (%s)\n%s=%s\n' "$pkg" "$directive" "$so" > "${dir}/etc/conf.d/50-pie-${stem}.ini"
            echo "Enabled ${so} -> ${dir}/etc/conf.d/50-pie-${stem}.ini"
        done <<< "$new_so"
    done
}

install_or_upgrade_php() (
    local mode="$1" ver="$2" dir arch bundle stage tag
    is_supported_ver "$ver" || { echo "Unsupported PHP series: ${ver} (available: ${SUPPORTED_VERSIONS[*]})" >&2; exit 2; }
    dir="$(php_dir "$ver")"
    arch="$(armilore_arch)"
    tag="${ARMILORE_RELEASE_TAG:-pkg-php-${ver}}"
    [[ ${ARMILORE_APP_VERSION:-$ver} == "$ver" ]] || { echo "PHP selection mismatch" >&2; exit 2; }

    if [[ $mode == install && -x "$dir/sbin/php-fpm" ]]; then echo "PHP $ver already installed" >&2; exit 1; fi
    if [[ $mode == upgrade && ! -x "$dir/sbin/php-fpm" ]]; then echo "PHP $ver is not installed" >&2; exit 1; fi
    mkdir -p "$ARMILORE_TMP_DIR"
    stage="$(mktemp -d "${ARMILORE_TMP_DIR}/php-${ver}-stage-XXXXXX")"
    bundle="$stage/.bundle.tar.gz"
    trap 'rm -rf -- "${stage:?}"' EXIT

    echo '[progress] 15'
    resolve_profile "$dir"
    runtime_archive php "$ver" "$arch" "$tag" "$bundle"

    echo '[progress] 50'
    tar --no-same-owner -xzf "$bundle" -C "$stage"
    if [[ ! -x $stage/bin/php || ! -x $stage/sbin/php-fpm || ! -x $stage/bin/phpize ||
          ! -x $stage/bin/php-config || ! -d $stage/include/php || ! -f $stage/VERSION ]]; then
        echo "Incomplete PHP $ver bundle" >&2
        exit 1
    fi
    local actual_full fpm_version
    actual_full="$("$stage/bin/php" -n -r 'echo PHP_VERSION;')"
    fpm_version="$("$stage/sbin/php-fpm" -n -v)"
    if [[ $actual_full != "$ver" || $(<"$stage/VERSION") != "$ver" || $fpm_version != "PHP $ver "* ]]; then
        echo "PHP bundle version mismatch for $ver" >&2
        exit 1
    fi
    armilore_ensure_web_user
    mkdir -p "$dir"
    deployment_begin "$dir" "$(php_unit "$ver")" etc
    printf '%s\n' "$ARG_PROFILE" > "$stage/PROFILE"
    deployment_swap bin sbin lib include share VERSION PROFILE
    # Preserve locally compiled extensions when the ABI directory is unchanged.
    if [[ -d "$deployment_backup/lib/php/extensions" ]]; then
        for ext in "$deployment_backup"/lib/php/extensions/*/*.so; do
            [[ -f $ext ]] || continue
            dest="$dir/lib/php/extensions/$(basename "$(dirname "$ext")")"
            if [[ -d $dest && ! -e "$dest/$(basename "$ext")" ]]; then cp -a "$ext" "$dest/"; fi
        done
    fi
    if [[ -d "$stage/etc" ]]; then
        mkdir -p "${dir}/etc"
        for f in "$stage"/etc/*; do
            local base
            base="$(basename "$f")"
            [[ -e "${dir}/etc/${base}" ]] || cp -a "$f" "${dir}/etc/${base}"
        done
    fi

    relocate_prefix "$ver"
    write_php_configs "$ver"
    write_php_unit "$ver"

    echo '[progress] 80'
    php_fpm_cmd "$ver" -t
    if [[ -n ${ARG_EXTENSIONS:-} && $mode == install ]]; then
        pie_install_list "$ver" "$ARG_EXTENSIONS"
        php_fpm_cmd "$ver" -t
    fi

    deployment_start "$mode"
    for attempt in {1..50}; do
        if [[ -S "$dir/run/php-fpm.sock" ]]; then break; fi
        sleep 0.1
    done
    test -S "$dir/run/php-fpm.sock" || { echo 'Missing FPM socket' >&2; exit 1; }
    php_cli_cmd "$ver" -v
    deployment_commit "$ver"
)

case "$1" in
    detect)
        shopt -s nullglob
        installed=()
        any_running=false
        for bin in "${PHP_BASE}"/*/sbin/php-fpm; do
            v="$(basename "$(dirname "$(dirname "$bin")")")"
            if [[ -n ${ARMILORE_VERIFY_VERSION:-} && $v != "$ARMILORE_VERIFY_VERSION" ]]; then continue; fi
            installed+=("$v")
            if [[ -S "$PHP_BASE/$v/run/php-fpm.sock" ]] && systemctl is-active --quiet "$(php_unit "$v")"; then
                any_running=true
            fi
        done
        if [[ ${#installed[@]} -eq 0 ]]; then
            echo absent
            exit 0
        fi
        status=stopped
        if $any_running; then status=running; fi
        latest=()
        check=''
        if [[ ${CHECK_UPDATES:-} == 1 ]]; then
            for v in "${installed[@]}"; do
                actual="$(cat "$(php_dir "$v")/VERSION" 2>/dev/null || true)"
                release_tag=''
                IFS=, read -ra releases <<< "${ARMILORE_RELEASES:-}"
                for item in "${releases[@]}"; do
                    if [[ ${item%%=*} == "$v" ]]; then release_tag="${item#*=}"; break; fi
                done
                if [[ -z $release_tag ]] && is_supported_ver "$v"; then release_tag="pkg-php-$v"; fi
                if [[ -z $release_tag ]]; then check=unknown; continue; fi
                remote="$(curl --proto '=https' --proto-redir '=https' -fsSL --max-time 2 "$(armilore_download_url "$release_tag" VERSION)" 2>/dev/null | tr -d '\r\n' || true)"
                if [[ -z $actual || -z $remote ]]; then
                    check=unknown
                elif newer_version "$actual" "$remote"; then
                    latest+=("$remote")
                fi
            done
        fi
        IFS=,
        printf '%s\t%s\t%s\t%s\n' "$status" "${installed[*]}" "${latest[*]}" "$check"
        exit 0 ;;

    inventory)
        shopt -s nullglob
        for bin in "${PHP_BASE}"/*/sbin/php-fpm; do
            ver="$(basename "$(dirname "$(dirname "$bin")")")"
            dir="$(php_dir "$ver")"
            status=stopped
            if systemctl is-active --quiet "$(php_unit "$ver")" && [[ -S "$dir/run/php-fpm.sock" ]]; then status=running; fi
            socket="${dir}/run/php-fpm.sock"
            count="$(php_cli_cmd "$ver" -m 2>/dev/null | grep -c '^[A-Za-z]' || true)"
            printf '%s\t%s\t%s\t%s\n' "$ver" "$socket" "$count" "$status"
        done
        exit 0 ;;

    extensions)
        cat <<'EOF'
phpredis/phpredis
apcu/apcu
igbinary/igbinary
imagick/imagick
xdebug/xdebug
mongodb/mongodb-extension
swoole/swoole
msgpack/msgpack
protobuf/protobuf
yaml/yaml
amqp/amqp
memcached/memcached
EOF
        exit 0 ;;

    installed_extensions)
        ver="${ARG_VERSION:?Missing version}"
        dir="$(php_dir "$ver")"
        shopt -s nullglob
        for f in "${dir}"/etc/conf.d/50-pie-*.ini; do
            base="$(basename "$f" .ini)"
            printf '%s\n' "${base#50-pie-}"
        done | sort -u
        exit 0 ;;

    install)
        install_or_upgrade_php install "${ARG_VERSION:?Missing version}" ;;

    upgrade)
        install_or_upgrade_php upgrade "${ARG_VERSION:?}" ;;

    uninstall)
        ver="${ARG_VERSION:?}"
        is_supported_ver "$ver" || exit 2
        dir="$(php_dir "$ver")"
        unit="$(php_unit "$ver")"
        systemctl disable --now "$unit" 2>/dev/null || true
        rm -f "/etc/systemd/system/${unit}"
        systemctl daemon-reload
        [[ -L /usr/local/bin/php && $(readlink -f /usr/local/bin/php 2>/dev/null || true) == "${dir}/bin/php" ]] && rm -f /usr/local/bin/php
        rm -rf "$dir"
        echo "Removed standalone PHP ${ver} completely from ${dir}." ;;

    start|stop|restart|reload)
        ver="${ARG_VERSION:?}"
        systemctl "$1" "$(php_unit "$ver")" ;;

    set-default)
        ver="${ARG_VERSION:?}"
        link_default_cli "$ver"
        /usr/local/bin/php -v ;;

    modules)
        php_cli_cmd "${ARG_VERSION:?}" -m ;;

    test)
        php_fpm_cmd "${ARG_VERSION:?}" -t ;;

    tuning)
        php_fpm_cmd "${ARG_VERSION:?}" -tt 2>&1 | grep -E 'pm\.max_children|pm\.max_requests|php_admin_value\[(memory_limit|upload_max_filesize|post_max_size|max_execution_time)\]' ;;
    tune)
        ver="${ARG_VERSION:?}"
        dir="$(php_dir "$ver")"
        unit="$(php_unit "$ver")"
        file="$dir/etc/php-fpm.d/zz-armilore.conf"
        [[ -f "$dir/etc/php-fpm.d/www.conf" && ! -L "$file" ]] || exit 2
        for value in "$ARG_WORKERS" "$ARG_REQUESTS" "$ARG_MEMORY" "$ARG_UPLOAD" "$ARG_SECONDS"; do
            [[ $value =~ ^[1-9][0-9]{0,5}$ ]] || exit 2
        done
        (( ARG_WORKERS >= 8 && ARG_WORKERS <= 2048 && ARG_MEMORY >= 16 && ARG_MEMORY <= 16384 && ARG_UPLOAD <= 4096 && ARG_SECONDS <= 86400 )) || exit 2
        active=0
        if systemctl is-active --quiet "$unit"; then active=1; fi
        stage="$(mktemp -d "$dir/etc/.tune-XXXXXXXX")"
        changed=0
        rollback_tuning() {
            if (( changed )); then
                if [[ -f "$stage/old" ]]; then
                    mv -f -- "$stage/old" "$file" || return 1
                else
                    rm -f -- "$file" || return 1
                fi
                if (( active )); then systemctl reload "$unit" || echo "FPM reload failed after rollback" >&2; fi
            fi
            rm -f -- "$stage/old" "$stage/new"
            rmdir "$stage"
        }
        trap rollback_tuning EXIT
        if [[ -e "$file" ]]; then
            [[ -f "$file" ]] || exit 2
            cp -p -- "$file" "$stage/old"
        fi
        cat > "$stage/new" <<EOF
[www]
pm.max_children = $ARG_WORKERS
pm.max_requests = $ARG_REQUESTS
php_admin_value[memory_limit] = ${ARG_MEMORY}M
php_admin_value[upload_max_filesize] = ${ARG_UPLOAD}M
php_admin_value[post_max_size] = $((ARG_UPLOAD + 8))M
php_admin_value[max_execution_time] = $ARG_SECONDS
EOF
        chmod 0644 "$stage/new"
        changed=1
        mv -f -- "$stage/new" "$file"
        php_fpm_cmd "$ver" -t
        if (( active )); then systemctl reload "$unit"; fi
        changed=0
        cat "$file" ;;
    info)
        ver="${ARG_VERSION:?}"
        dir="$(php_dir "$ver")"
        php_cli_cmd "$ver" -v
        php_cli_cmd "$ver" --ini
        echo "FPM Socket: ${dir}/run/php-fpm.sock"
        if [[ -x "${ARMILORE_TOOLS_DIR}/pie" ]]; then
            echo "PIE Binary: ${ARMILORE_TOOLS_DIR}/pie"
            php_cli_cmd "$ver" "${ARMILORE_TOOLS_DIR}/pie" --version 2>/dev/null || true
        fi ;;

    add)
        ver="${ARG_VERSION:?}"
        pie_install_list "$ver" "${ARG_EXTENSIONS:?}"
        php_fpm_cmd "$ver" -t
        systemctl reload "$(php_unit "$ver")"
        php_cli_cmd "$ver" -m ;;

    remove)
        ver="${ARG_VERSION:?}"
        dir="$(php_dir "$ver")"
        ext_dir="$("${dir}/bin/php-config" --extension-dir)"
        IFS=, read -ra names <<< "${ARG_EXTENSIONS:?}"
        for ext in "${names[@]}"; do
            [[ -z $ext ]] && continue
            if [[ $ext == opcache ]]; then
                echo "[warning] ${ext} protected"
                continue
            fi
            ini="${dir}/etc/conf.d/50-pie-${ext}.ini"
            if [[ ! -f $ini ]]; then
                echo "[warning] ${ext} removal_failed"
                continue
            fi
            rm -f "$ini" "${ext_dir}/${ext}.so"
            echo "Removed ${ext} from PHP ${ver}"
        done
        php_fpm_cmd "$ver" -t
        systemctl reload "$(php_unit "$ver")"
        php_cli_cmd "$ver" -m ;;

    *)
        exit 2 ;;
esac
