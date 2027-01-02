#!/usr/bin/env bash
# The package list travels with the active .env and its immutable rollback
# snapshot. The user-editable base Compose template always names the upstream
# image. Only the generated override selects a locally built layer.
php_stage='' php_layer_target='' php_requested_packages='' php_packages=''
php_local_ref='' php_prior_id='' php_built_id='' php_validate=0

php_mirror_host() {
    case "$1" in
        default) return 0 ;;
        ustc) printf mirrors.ustc.edu.cn ;;
        tuna) printf mirrors.tuna.tsinghua.edu.cn ;;
        aliyun) printf mirrors.aliyun.com ;;
        tencent) printf mirrors.cloud.tencent.com ;;
        huawei) printf repo.huaweicloud.com ;;
        *) echo 'Unknown extension mirror' >&2; return 2 ;;
    esac
}

php_change_layer() {
    local operation="$1" cid="$2" dir="$3" package="$4" item current
    local ARMILORE_CURRENT_NAME="${ARMILORE_CONTAINER_NAME:-armilore-$ARMILORE_INSTANCE_NAME}"
    local ARG_TAG
    ARG_TAG="$(sed -n 's/^APP_IMAGE_TAG=//p' "$dir/.env")"
    current="$(sed -n 's/^ARMILORE_PIE_PACKAGES=//p' "$dir/.env")"
    php_inventory verify "$cid" "$current"
    local packages
    IFS=, read -ra packages <<< "$current"
    for item in "${packages[@]}"; do
        if [[ $item != "$package" ]]; then
            php_requested_packages+="${php_requested_packages:+,}$item"
        fi
    done
    if [[ $operation == extension-install ]]; then
        php_requested_packages+="${php_requested_packages:+,}$package"
    fi
    php_layer_target="$cid"
    container_compose_app reconfigure php "conf,logs"
}

# Feed only this Dockerfile to Docker. The instance's settings, secrets, logs
# and site files must never be sent as build context to a third-party package.
php_layer_recipe() {
    local tag="$1" packages="$2" item names
    [[ $tag =~ ^8\.[456]\.[0-9]+$ && ${#packages} -le 4096 &&
       $packages != *$'\n'* && $packages != *, && $packages != ,* && $packages != *,,* ]] || return 2
    IFS=, read -ra names <<< "$packages"
    printf '# syntax=docker/dockerfile:1\nFROM ghcr.io/armilore/php:%s-fpm\n' "$tag"
    printf 'LABEL org.armilore.php.instance="%s"\n' "$inst"
    printf "RUN <<'LAYER'\nset -eu\n"
    local host
    host="$(php_mirror_host "${ARMILORE_PACKAGE_MIRROR:-default}")" || return 2
    if [[ -n $host ]]; then
        printf "mirror='%s'\n" "$host"
        cat <<'MIRROR'
for source in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [ -f "$source" ] || continue
    sed -i -E "s|https?://deb\.debian\.org/|https://$mirror/|g" "$source"
done
composer_url="https://$mirror/composer"
if [ "$mirror" = repo.huaweicloud.com ]; then composer_url="https://$mirror/repository/php"; fi
# Some Debian mirrors do not carry a Packagist index. Keep signature and
# certificate checks on and retain official Composer sources in that case.
if php -n -r '
    $context = stream_context_create(["http" => ["timeout" => 5, "follow_location" => 0]]);
    $data = @file_get_contents($argv[1] . "/packages.json", false, $context, 0, 1048576);
    $index = json_decode($data ?: "", true);
    exit(isset($index["metadata-url"]) || isset($index["provider-includes"]) ? 0 : 1);
' "$composer_url"; then
    COMPOSER_ALLOW_SUPERUSER=1 composer config --global repos.packagist composer "$composer_url"
else
    echo 'No Composer index at the chosen mirror, using Packagist.' >&2
fi
MIRROR
    fi
    printf 'set --'
    for item in "${names[@]}"; do
        [[ ${#item} -le 128 && $item =~ ^[a-z0-9]+([._-][a-z0-9]+)*/[a-z0-9]+([._-][a-z0-9]+)*$ ]] || return 2
        printf " '%s'" "$item"
    done
    printf '\n'
    cat <<'DOCKERFILE'
export PIE_WORKING_DIRECTORY=/tmp/pie
index=0
extdir="$(php-config --extension-dir)"
for package do
    php -r 'echo json_encode(get_loaded_extensions(), JSON_THROW_ON_ERROR);' > /tmp/before.json
    find "$extdir" -maxdepth 1 -type f -name '*.so' -printf '%f\n' | LC_ALL=C sort > /tmp/before.so
    pie install --no-interaction --no-cache --skip-enable-extension "$package"
    find "$extdir" -maxdepth 1 -type f -name '*.so' -printf '%f\n' | LC_ALL=C sort > /tmp/after.so
    module="$(LC_ALL=C comm -13 /tmp/before.so /tmp/after.so)"
    case "$module" in
        ''|[!a-zA-Z0-9]*|*[!a-zA-Z0-9_.-]*) echo "Expected one new PHP module for $package" >&2; exit 1 ;;
    esac
    # Keep the loader in the image. Both conf.d and extensions-enabled are
    # hidden under bind mounts once the instance is running.
    index=$((index+1))
    docker-php-ext-enable --ini-name "$PHP_INI_DIR/extensions.d/$(printf '90-pie-%03d.ini' "$index")" "$module"
    # Resolve the real module name instead of guessing it from vendor/package.
    php -r '
        $path = "/usr/local/etc/php/pie-extensions.json";
        $installed = is_file($path) ? json_decode(file_get_contents($path), true, flags: JSON_THROW_ON_ERROR) : [];
        $before = json_decode(file_get_contents("/tmp/before.json"), true, flags: JSON_THROW_ON_ERROR);
        $added = array_values(array_diff(get_loaded_extensions(), $before));
        $catalog = json_decode(file_get_contents("/usr/local/etc/php/available-extensions.json"), true, flags: JSON_THROW_ON_ERROR);
        if (count($added) !== 1 || !preg_match("/^[a-z][a-z0-9_-]*$/iD", $added[0])
            || in_array(strtolower($added[0]), [...$catalog["core"], ...array_column($catalog["optional"], "module")], true)) {
            throw new RuntimeException("PIE must provide one distinct loadable module");
        }
        $installed[$argv[1]] = $added[0];
        if (file_put_contents($path, json_encode($installed, JSON_THROW_ON_ERROR)) === false) {
            throw new RuntimeException("Cannot record the PIE package");
        }
    ' "$package"
done
chmod 0444 "$PHP_INI_DIR/pie-extensions.json" "$PHP_INI_DIR"/extensions.d/90-pie-*.ini
rm -rf /tmp/pie /tmp/before.json /tmp/before.so /tmp/after.so /root/.cache
LAYER
DOCKERFILE
}

php_initial_selection() {
    local base="$1" enabled="$dir/conf/extensions-enabled" kind name selection
    local defaults=sockets,soap,xsl,calendar,gettext,pcntl,shmop,sysvsem,redis,imagick
    # Preserve the old image defaults on the first upgrade to a managed catalog.
    # An explicitly empty selection always requests just the locked core.
    if (( release_rebuild )); then defaults=sockets,soap,xsl,calendar,gettext,redis,imagick; fi
    selection="$(php_inventory select "$base" "${ARG_EXTENSIONS-$defaults}")"
    mkdir -m 0755 "$php_stage/new"
    while IFS=' ' read -r kind name; do
        case "$kind" in
            prebuilt) php_enable_file "$php_stage/new" "$name" ;;
            pie) php_packages+="${php_packages:+,}$name" ;;
            '') ;;
            *) return 2 ;;
        esac
    done <<< "$selection"
    if [[ -d $enabled ]]; then
        local file
        for file in "$enabled"/* "$enabled"/.[!.]* "$enabled"/..?*; do
            [[ -e $file || -L $file ]] || continue
            [[ -f $file && ! -L $file && ${file##*/} =~ ^10-[a-z][a-z0-9_-]*\.ini$ ]] ||
                { echo 'Conflicting file in extensions-enabled' >&2; return 1; }
        done
        mv -T -- "$enabled" "$php_stage/previous"
    else
        touch "$php_stage/created"
    fi
    mv -T -- "$php_stage/new" "$enabled"
}

php_use_layer() {
    local ref="$1"
    if [[ ! -f $override_next ]]; then
        printf 'services:\n  %s:\n' "$service_name" > "$override_next"
        candidate+=(-f "$override_next")
    fi
    _clear_compose_image "$override_next" "$cname"
    if [[ -n $ref ]]; then printf '    image: %s\n' "$ref" >> "$override_next"; fi
}

php_prepare_layer() {
    local base="ghcr.io/armilore/php:$wanted-fpm" ref="armilore-php-$inst:$wanted-fpm"
    local enabled="$dir/conf/extensions-enabled" recipe="$dir/.armilore-pie" active
    [[ ! -L $dir/conf && ! -L $enabled && ! -L $dir/conf/conf.d && ! -L $recipe &&
       ! -L $recipe/Dockerfile && ( ! -e $recipe/Dockerfile || -f $recipe/Dockerfile ) ]] || return 1
    if ! grep -Fq ':/usr/local/etc/php/extensions-enabled:ro' "$file"; then
        # A rollback can intentionally restore a pre-catalog image and template.
        [[ $action == rollback ]] && return 0
        echo 'Refresh the Compose template to enable the PHP extension catalog' >&2
        return 1
    fi
    php_validate=1
    php_stage="$(mktemp -d "$dir/.armilore-extensions-XXXXXXXX")"
    if [[ -n $php_layer_target ]]; then
        [[ $php_layer_target == "$(compose_container_id)" ]] || return 1
        # A workbench action receives no resource settings. Keep the entire
        # original override and preserve the previous release for rollback.
        record_history=0
        cp -p "$snapshot/.env" "$next"
        if [[ -f $snapshot/docker-compose.override.yml ]]; then
            cp -p "$snapshot/docker-compose.override.yml" "$override_next"
        fi
        php_packages="$php_requested_packages"
    elif [[ $action == install || ( $release_rebuild == 1 && ! -d $enabled ) ]]; then
        active="$("${candidate[@]}" config --images)"
        [[ -n $active && $active != *$'\n'* ]] || return 1
        php_initial_selection "$active"
    elif [[ $action == reconfigure ]]; then
        php_packages="$(sed -n 's/^ARMILORE_PIE_PACKAGES=//p' "$snapshot/.env")"
    else
        php_packages="$(sed -n 's/^ARMILORE_PIE_PACKAGES=//p' "$next")"
    fi
    [[ -d $enabled ]] || { echo 'Missing extension configuration' >&2; return 1; }
    if [[ $action == reconfigure || $action == install || $release_rebuild == 1 ]]; then
        sed -i '/^ARMILORE_PIE_PACKAGES=/d' "$next"
        printf 'ARMILORE_PIE_PACKAGES=%s\n' "$php_packages" >> "$next"
    fi
    if [[ -n $php_packages ]]; then
        mkdir -p -- "$recipe"
        local ARMILORE_PACKAGE_MIRROR
        ARMILORE_PACKAGE_MIRROR="$(compose_setting "$next" ARMILORE_PACKAGE_MIRROR default)"
        php_layer_recipe "$wanted" "$php_packages" > "$php_stage/Dockerfile"
    fi
    if [[ $action == rollback ]]; then
        # The transaction selected the previous immutable image ID.
        return 0
    fi
    if [[ -n $php_layer_target ]]; then
        php_use_layer ''
        keep_id=''
    fi
    if [[ -z $php_packages ]]; then
        if [[ -n $php_layer_target ]]; then
            [[ $("${candidate[@]}" config --images) == "$base" ]] || return 1
            docker image inspect "$base" >/dev/null 2>&1 || docker image pull "$base"
            keep_id="$(docker image inspect --format '{{.Id}}' "$base")"
        fi
        return 0
    fi
    if [[ -n $keep_id ]]; then
        # Reconfigure and local rebuild must keep the original immutable layer.
        if [[ $(docker image inspect --format '{{.Id}}' "$ref" 2>/dev/null || true) == "$keep_id" ]]; then
            php_use_layer "$ref"
        fi
        return 0
    fi
    if [[ $action == rebuild && $missing == 1 && $pull_flag == 0 ]]; then
        active="$("${candidate[@]}" config --images)"
        if docker image inspect "$active" >/dev/null 2>&1; then return 0; fi
        [[ $active == "$ref" ]] || return 1
        php_use_layer ''
    fi
    [[ $("${candidate[@]}" config --images) == "$base" ]] ||
        { echo 'PIE layers require the official Armilore PHP base image' >&2; return 1; }
    php_prior_id="$(docker image inspect --format '{{.Id}}' "$ref" 2>/dev/null || true)"
    if [[ -n $php_prior_id ]]; then
        [[ $(docker image inspect --format '{{index .Config.Labels "org.armilore.php.instance"}}' "$php_prior_id") == "$inst" ]] ||
            { echo 'Local image tag belongs to another deployment' >&2; return 1; }
    fi
    docker build --load --iidfile "$php_stage/image.id" - < "$php_stage/Dockerfile"
    php_built_id="$(docker image inspect --format '{{.Id}}' "$(<"$php_stage/image.id")")"
    [[ $php_built_id =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
    [[ $(docker image inspect --format '{{.Id}}' "$ref" 2>/dev/null || true) == "$php_prior_id" ]] || return 1
    php_local_ref="$ref"
    docker image tag "$php_built_id" "$ref"
    php_use_layer "$ref"
    keep_id="$php_built_id"
}

prepare_deploy() {
    local recipe="$dir/.armilore-pie" item
    php_prepare_layer
    php_prepare_tcp
    (( php_validate )) || return 0
    php_prepare_status
    # A slow build or a pull when removing the final package can outlive
    # the container or settings reviewed at the start of the operation.
    if [[ -n $php_layer_target ]]; then
        [[ $php_layer_target == "$(compose_container_id)" ]] || return 1
        for item in .env docker-compose.yml docker-compose.override.yml; do
            if [[ -e $dir/$item || -e $snapshot/$item ]]; then
                cmp -s -- "$dir/$item" "$snapshot/$item" || return 1
            fi
        done
    fi
    # Persist the recipe inside the transaction so a write failure stops the
    # switch and a later Compose failure can restore the old file.
    [[ ! -L $recipe && ! -L $recipe/Dockerfile ]] || return 1
    if [[ -f $recipe/Dockerfile ]]; then
        if [[ -f $php_stage/Dockerfile ]] && cmp -s -- "$recipe/Dockerfile" "$php_stage/Dockerfile"; then
            return 0
        fi
        mv -T -- "$recipe/Dockerfile" "$php_stage/previous-Dockerfile"
    elif [[ -f $php_stage/Dockerfile ]]; then
        touch "$php_stage/created-Dockerfile"
    fi
    if [[ -f $php_stage/Dockerfile ]]; then
        mv -fT -- "$php_stage/Dockerfile" "$recipe/Dockerfile"
    fi
}

verify_deploy() {
    local cid
    if (( php_validate )); then
        cid="$(compose_container_id)"
        php_verify_tcp "$cid"
        php_check_mount "$cid" "$dir"
        php_check_config "$cid"
        php_inventory verify "$cid" "$php_packages"
        if [[ -n $php_layer_target ]]; then
            php_reload "$cid"
        else
            # Compose can report running before FPM has opened its sockets.
            php_fpm_status "$cid" 0 >/dev/null
        fi
    fi
}

finish_deploy() {
    local code="$1" enabled="$dir/conf/extensions-enabled" recipe="$dir/.armilore-pie"
    if (( code != 0 )) && [[ -n $php_tcp_change ]]; then
        php_restore_tcp || return 1
    fi
    [[ -n $php_stage && -d $php_stage && ! -L $php_stage ]] || return 0
    if (( code != 0 )); then
        if [[ -f $php_stage/previous-www ]]; then
            [[ ! -L $dir/conf && ! -L $dir/conf/php-fpm.d ]] &&
                mv -fT -- "$php_stage/previous-www" "$dir/conf/php-fpm.d/www.conf" || return 1
        fi
        if [[ -f $php_stage/previous-Dockerfile ]]; then
            [[ ! -L $recipe ]] && mv -fT -- "$php_stage/previous-Dockerfile" "$recipe/Dockerfile" || return 1
        elif [[ -f $php_stage/created-Dockerfile ]]; then
            [[ ! -L $recipe ]] && rm -f -- "$recipe/Dockerfile" || return 1
        fi
        if [[ -d $php_stage/previous || -e $php_stage/created ]]; then
            if [[ -d $enabled ]]; then mv -T -- "$enabled" "$php_stage/rejected" || return 1; fi
            if [[ -d $php_stage/previous ]]; then mv -T -- "$php_stage/previous" "$enabled" || return 1; fi
        fi
        if [[ -n $php_local_ref && $(docker image inspect --format '{{.Id}}' "$php_local_ref" 2>/dev/null) == "$php_built_id" ]]; then
            if [[ -n $php_prior_id ]]; then
                docker image tag "$php_prior_id" "$php_local_ref" || return 1
            else
                docker image rm "$php_local_ref" >/dev/null || echo 'Unused image retained' >&2
            fi
        fi
    fi
    rm -rf -- "$php_stage"
}
