#!/usr/bin/env bash
# Sourced by the standalone recipe after php_dir and the CLI wrappers.

# Keep human-readable "modules" output for the terminal. The workbench needs
# the loaded name and ownership, including built-ins and unmanaged extensions.
module_report() {
    local ver="$1" dir builtin loaded name slug origin ini in_list=0
    dir="$(php_dir "$ver")"
    loaded="$(php_cli_cmd "$ver" -m)" || return 1
    builtin="$("$dir/bin/php" -n -m)" || return 1
    printf 'extensions-v1\n'
    local -A seen=() core=()
    while IFS= read -r name; do
        [[ $name =~ ^[[:alnum:]_][[:alnum:]_.[:space:]-]*$ ]] || continue
        core[${name,,}]=1
    done <<< "$builtin"
    while IFS= read -r name; do
        case "$name" in
            '[PHP Modules]'|'[Zend Modules]') in_list=1; continue ;;
            '['*) in_list=0; continue ;;
        esac
        (( in_list )) || continue
        [[ $name =~ ^[[:alnum:]_][[:alnum:]_.[:space:]-]*$ ]] || continue
        slug="${name#Zend }"
        slug="${slug,,}"
        [[ -z ${seen[$slug]:-} ]] || continue
        seen[$slug]=1
        ini="$dir/etc/conf.d/50-pie-$slug.ini"
        origin=external
        if [[ ${core[${name,,}]:-} == 1 ]]; then
            origin=core
        elif [[ -f $ini && ! -L $ini ]]; then
            origin=managed
        fi
        printf '%s\t%s\t%s\n' "$slug" "$name" "$origin"
    done <<< "$loaded"
    (( ${#seen[@]} > 0 ))
}

# PHP may warn and exit successfully even when an extension can no longer load.
loaded_module_names() {
    module_report "$1" | awk -F '\t' 'NR>1 {print $1}' | LC_ALL=C sort -u
}

verify_retained_modules() {
    local ver="$1" previous="$2" current missing
    shift 2
    current="$(loaded_module_names "$ver")" || return 1
    # Exempt only explicitly selected removals, never their dependants.
    if (( $# )); then
        current="$(printf '%s\n' "$current" "$@" | LC_ALL=C sort -u)"
    fi
    missing="$(LC_ALL=C comm -23 <(printf '%s\n' "$previous") <(printf '%s\n' "$current"))"
    if [[ -n $missing ]]; then
        printf 'Change would drop other loaded PHP modules:\n%s\n' "$missing" >&2
        return 1
    fi
}

extension_directory() {
    local dir="$1" path
    path="$("$dir/bin/php-config" --extension-dir)"
    [[ $path == "$dir"/lib/php/extensions/* && $(realpath -m -- "$path") == "$path" ]] ||
        { echo 'Invalid PHP extension directory' >&2; return 1; }
    printf '%s\n' "$path"
}

pie_install_list() {
    local ver="$1" csv="$2" dir ext_dir
    dir="$(php_dir "$ver")"
    ext_dir="$(extension_directory "$dir")"
    mkdir -p "$ext_dir"
    local -a pkgs enabled=()
    local pkg index=0 start=${3:-0} span=${4:-100}
    IFS=, read -ra pkgs <<< "$csv"
    for pkg in "${pkgs[@]}"; do
        [[ $pkg =~ ^[a-z0-9][a-z0-9_.-]*/[a-z0-9][a-z0-9_.-]*(:[a-zA-Z0-9_.^~-]+)?$ && $pkg != builtin/* ]] ||
            { echo 'Invalid PIE package selection' >&2; return 2; }
    done
    build_deps php-extensions "$csv" </dev/null
    armilore_ensure_pie
    local PATH="$dir/bin:$PATH" LC_ALL=C
    export LC_ALL
    for pkg in "${pkgs[@]}"; do
        echo "[progress] $((start + span * index / ${#pkgs[@]}))"
        ((index+=1))
        echo "Installing PHP ${ver} extension via PIE: ${pkg}"

        local before after new_so
        before="$(find "$ext_dir" -maxdepth 1 -type f -name '*.so' -printf '%f\n' 2>/dev/null | sort)"
        if ! PHP_INI_SCAN_DIR="${dir}/etc/conf.d" "${dir}/bin/php" -c "${dir}/etc/php.ini" \
            "${ARMILORE_TOOLS_DIR}/pie" install --no-interaction --skip-enable-extension \
            --with-php-config="${dir}/bin/php-config" "$pkg"; then
            echo "Failed to install PHP extension: $pkg" >&2
            return 1
        fi
        after="$(find "$ext_dir" -maxdepth 1 -type f -name '*.so' -printf '%f\n' 2>/dev/null | sort)"
        new_so="$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after"))"

        # If extension .so already existed (reinstall), derive stem from package name
        if [[ -z $new_so ]]; then
            local guess="${pkg#*/}"
            guess="${guess%%:*}"
            guess="${guess#php-}"
            guess="${guess#php}"
            guess="${guess%-extension}"
            [[ -f "${ext_dir}/${guess}.so" ]] && new_so="${guess}.so"
        fi

        [[ -n $new_so ]] || { echo "PIE did not install a loadable module for $pkg" >&2; return 1; }
        while IFS= read -r so; do
            [[ -z $so ]] && continue
            local stem="${so%.so}"
            [[ $stem =~ ^[a-zA-Z0-9_-]+$ && ! -L "$dir/etc/conf.d/50-pie-$stem.ini" ]] ||
                { echo "Invalid module file for $pkg" >&2; return 1; }
            local directive="extension"
            [[ $stem == xdebug || $stem == opcache || $stem == *ioncube* ]] && directive="zend_extension"
            printf '; Installed via PIE (%s)\n%s=%s\n' "$pkg" "$directive" "$so" > "${dir}/etc/conf.d/50-pie-${stem}.ini"
            if ! php_cli_cmd "$ver" -r 'exit(extension_loaded($argv[1]) ? 0 : 1);' -- "$stem"; then
                rm -f -- "${dir}/etc/conf.d/50-pie-${stem}.ini"
                echo "PHP ${ver} could not load ${so} for ${pkg}" >&2
                return 1
            fi
            enabled+=("$stem")
            echo "Enabled ${so} -> ${dir}/etc/conf.d/50-pie-${stem}.ini"
        done <<< "$new_so"
    done
    php_cli_cmd "$ver" -r 'foreach (array_slice($argv, 1) as $name) {
        if (!extension_loaded($name)) { fwrite(STDERR, "PHP extension $name did not load with the full selection\n"); exit(1); }
        $version = function_exists("phpversion") ? phpversion($name) : false;
        echo "[loaded] ", $name, $version ? " ".$version : "", PHP_EOL;
    }' -- "${enabled[@]}"
}

# Snapshot only the extension binaries and the INI files owned by PIE.
# Do not overwrite unrelated php.ini or FPM configuration during recovery.
pie_change() (
    local action="$1" ver="$2" csv="$3" dir ext_dir unit state stage file stem
    local changed=0 reloading=0
    local -a names=()
    local loaded_before
    dir="$(php_dir "$ver")"
    ext_dir="$(extension_directory "$dir")"
    unit="$(php_unit "$ver")"
    state="$(deployment_state "$unit")"
    [[ -d $dir/etc/conf.d && ! -L $dir/etc/conf.d ]] || exit 1
    mkdir -p -- "$ext_dir"
    if [[ $action == remove ]]; then
        IFS=, read -ra names <<< "$csv"
        for stem in "${names[@]}"; do
            file="$dir/etc/conf.d/50-pie-$stem.ini"
            if [[ ! $stem =~ ^[a-z0-9_-]+$ || $stem == opcache || ! -f $file || -L $file ]]; then
                echo "Cannot remove unmanaged extension: $stem" >&2
                exit 1
            fi
        done
    fi
    loaded_before="$(loaded_module_names "$ver")"
    stage="$(mktemp -d "$dir/.extensions-XXXXXXXX")"
    shopt -s nullglob
    finish_extensions() {
        local rc=$? saved dst failed=0
        trap - EXIT
        trap '' TERM INT
        set +e
        if (( changed )); then
            echo '[rollback] started'
            for dst in "$ext_dir"/*.so "$dir"/etc/conf.d/50-pie-*.ini; do
                saved="$stage/${dst##*/}"
                if [[ ! -e $saved && ! -L $saved ]]; then
                    rm -f -- "$dst" || failed=1
                fi
            done
            for saved in "$stage"/*; do
                case "$saved" in
                    *.so) dst="$ext_dir/${saved##*/}" ;;
                    *.ini) dst="$dir/etc/conf.d/${saved##*/}" ;;
                esac
                mv -fT -- "$saved" "$dst" || failed=1
            done
            if (( !failed )); then
                verify_retained_modules "$ver" "$loaded_before" || failed=1
            fi
            if (( reloading && !failed )); then
                php_fpm_cmd "$ver" -t && systemctl reload "$unit" && systemctl is-active --quiet "$unit" || failed=1
            fi
            if (( failed )); then
                echo '[rollback] failed'
                echo "[rollback] PHP extension recovery incomplete. Inspect $stage" >&2
                exit 1
            fi
            echo '[rollback] restored'
            rc=1
        fi
        rm -rf -- "${stage:?}"
        exit "$rc"
    }
    trap finish_extensions EXIT
    trap 'exit 143' TERM INT
    for file in "$ext_dir"/*.so "$dir"/etc/conf.d/50-pie-*.ini; do
        [[ -f $file || -L $file ]] || exit 1
        cp -a --reflink=auto -- "$file" "$stage/"
    done
    changed=1
    if [[ $action == add ]]; then
        pie_install_list "$ver" "$csv"
    else
        for stem in "${names[@]}"; do
            rm -- "$dir/etc/conf.d/50-pie-$stem.ini"
        done
        php_cli_cmd "$ver" -r 'foreach (array_slice($argv, 1) as $name) {
            if (extension_loaded($name)) { fwrite(STDERR, "PHP extension $name is still loaded after removal\n"); exit(1); }
        }' -- "${names[@]}"
        for stem in "${names[@]}"; do
            rm -f -- "$ext_dir/$stem.so"
            echo "[removed] $stem"
        done
    fi
    verify_retained_modules "$ver" "$loaded_before" "${names[@]}"
    php_fpm_cmd "$ver" -t
    php_cli_cmd "$ver" -m
    if [[ $state == active ]]; then
        reloading=1
        systemctl reload "$unit"
        systemctl is-active --quiet "$unit"
    fi
    changed=0
)
