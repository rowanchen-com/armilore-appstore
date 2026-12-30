#!/usr/bin/env bash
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
    local ver="$1" dir ext_dir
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

    install_default php.ini "$ver" "${dir}/etc/conf.d/99-armilore.ini"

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
    local ver="$1" dir unit service_type=simple
    dir="$(php_dir "$ver")"
    unit="$(php_unit "$ver")"
    if [[ ,${ARG_PROFILE:-}, == *,systemd,* ]]; then service_type=notify; fi
    cat > "/etc/systemd/system/${unit}" <<EOF
[Unit]
Description=Armilore Standalone PHP ${ver} FastCGI Process Manager
After=network.target

[Service]
Type=${service_type}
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

install_or_upgrade_php() (
    local mode="$1" ver="$2" dir arch bundle stage tag
    dir="$(php_dir "$ver")"
    arch="$(armilore_arch)"
    tag="${ARMILORE_RELEASE_TAG:?}"

    if [[ $mode == install && -x "$dir/sbin/php-fpm" ]]; then echo "PHP $ver already installed" >&2; exit 1; fi
    if [[ $mode == upgrade && ! -x "$dir/sbin/php-fpm" ]]; then echo "PHP $ver is not installed" >&2; exit 1; fi
    mkdir -p "$ARMILORE_TMP_DIR"
    stage="$(mktemp -d "${ARMILORE_TMP_DIR}/php-${ver}-stage-XXXXXX")"
    bundle="$stage/.bundle.tar.gz"
    trap 'rm -rf -- "${stage:?}"' EXIT

    echo '[progress] 15'
    validate_modules avif,litespeed,systemd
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
    local loaded_before=''
    if [[ $mode == upgrade ]]; then loaded_before="$(loaded_module_names "$ver")"; fi
    deployment_begin "$dir" "$(php_unit "$ver")" etc "$mode"
    deployment_swap bin sbin lib include share VERSION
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
        pie_install_list "$ver" "$ARG_EXTENSIONS" 80 15
        php_fpm_cmd "$ver" -t
    fi

    if [[ $mode == upgrade ]]; then verify_retained_modules "$ver" "$loaded_before"; fi
    deployment_start "$mode"
    if (( !deployment_keep_stopped )); then
        for attempt in {1..50}; do
            if [[ -S "$dir/run/php-fpm.sock" ]]; then break; fi
            sleep 0.1
        done
        test -S "$dir/run/php-fpm.sock" || { echo 'Missing FPM socket' >&2; exit 1; }
    fi
    php_cli_cmd "$ver" -v
    deployment_commit "$ver"
)
