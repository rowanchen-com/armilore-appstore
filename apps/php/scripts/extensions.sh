#!/usr/bin/env bash
# Read the image's catalog with its own PHP. -n isolates the parser from
# user INIs and disable_functions. The separate php -m sees the real pool INIs.
php_inventory() {
    local mode="$1" source="$2" request="${3:-}" modules=''
    local command php_args=(-n)
    if [[ $mode == select ]]; then
        command=(docker run --network none --pull never --rm -i --entrypoint php)
    else
        modules="$(docker exec "$source" php -m)" || return 1
        command=(docker exec -i)
        php_args=(php -n)
    fi
    "${command[@]}" -e "OPERATION=$mode" -e "REQUEST=$request" -e "MODULES=$modules" \
        -e "TOGGLE=${4:-}" "$source" \
        "${php_args[@]}" <<'PHP'
<?php
function fail(string $message): never {
    file_put_contents('php://stderr', $message . "\n");
    exit(1);
}
function catalog(string $file): array {
    $path = '/usr/local/etc/php/' . $file;
    if (!is_file($path)) {
        fail("Missing $file. Upgrade the runtime image and Compose template.");
    }
    return json_decode(file_get_contents($path), true, flags: JSON_THROW_ON_ERROR);
}
function packageName(string $value): bool {
    return strlen($value) <= 128 && preg_match('~^[a-z0-9]+(?:[._-][a-z0-9]+)*/[a-z0-9]+(?:[._-][a-z0-9]+)*$~D', $value);
}
$catalog = catalog('available-extensions.json');
$mode = getenv('OPERATION');
$request = getenv('REQUEST');
$loaded = [];
foreach (explode("\n", getenv('MODULES')) as $line) {
    $module = trim($line);
    if ($module === '[PHP Modules]') {
        // Discard any startup warnings printed before the module list.
        $loaded = [];
    } elseif ($module !== '' && $module !== '[Zend Modules]') {
        $loaded[strtolower($module)] ??= $module;
    }
}
$enabled = '/usr/local/etc/php/extensions-enabled';
$rows = $aliases = $packages = [];
function addExtension(string $name, string $module, string $category, string $kind, ?string $pie, bool $supported): void {
    global $rows, $aliases, $loaded, $enabled, $mode;
    if (!preg_match('/^[a-z][a-z0-9_-]*$/D', $name) || isset($rows[$name])
        || ($pie !== null && (!packageName($pie) || isset($aliases[$pie])))) {
        fail('Invalid or overlapping PHP extension metadata');
    }
    $installed = isset($loaded[strtolower($module)]);
    $managed = $kind !== 'prebuilt' || is_file("$enabled/10-$name.ini");
    if ($mode === 'verify' && $managed && (!$installed || !$supported)) {
        fail("PHP did not load the configured extension $name");
    }
    $removable = $kind !== 'core' && $managed && ($installed || $kind === 'prebuilt');
    $rows[$name] = compact('name', 'module', 'category', 'kind', 'installed', 'removable', 'supported', 'pie');
    if ($pie !== null) {
        $aliases[$pie] = $name;
    }
}
foreach ($catalog['core'] as $name) {
    addExtension($name, $name === 'opcache' ? 'Zend OPcache' : $name, 'core', 'core', null, true);
}
foreach ($catalog['optional'] as $item) {
    $name = $item['name'];
    if ($item['file'] !== "$name.so" || $item['module'] !== $name) {
        fail('Unexpected prebuilt module name');
    }
    $available = $item['prebuilt'] && is_file(ini_get('extension_dir') . '/' . $item['file']);
    addExtension($name, $item['module'], $item['category'], 'prebuilt', $item['pie'], $available);
}
if (is_file('/usr/local/etc/php/pie-extensions.json')) {
    foreach (catalog('pie-extensions.json') as $package => $module) {
        addExtension(strtolower($module), $module, 'custom', 'pie', $package, true);
        $packages[] = $package;
    }
}
if ($mode === 'list') {
    ksort($loaded, SORT_STRING);
    $builtin = array_diff_key($loaded, $rows);
    foreach ($rows as $name => $row) {
        // A catalog ID may differ from the module reported by PHP (Zend OPcache).
        unset($builtin[strtolower($row['module'])]);
        $rows[$name]['origin'] = match ($row['kind']) {
            'core' => 'core',
            'prebuilt' => $row['pie'] === null ? 'official' : 'third_party',
            'pie' => 'pie',
        };
    }
    // Keep built-ins out of the action resolver and locked for older panels.
    foreach ($builtin as $name => $module) {
        $rows[$name] = [
            'name' => $name, 'module' => $module, 'category' => 'builtin',
            'kind' => 'core', 'origin' => 'builtin', 'pie' => null,
            'installed' => true, 'removable' => false, 'supported' => true,
        ];
    }
    echo json_encode([
        'core' => $catalog['core'],
        'loaded' => array_values($loaded),
        'builtin' => array_values($builtin),
        'extensions' => array_values($rows),
    ], JSON_THROW_ON_ERROR | JSON_UNESCAPED_SLASHES), "\n";
    exit;
}
if ($mode === 'verify') {
    if (implode(',', $packages) !== $request) {
        fail('The running PIE layer differs from the deployment');
    }
    if ($toggle = getenv('TOGGLE')) {
        [$action, $name] = explode(':', $toggle, 2);
        if (($rows[$name]['installed'] ?? null) !== ($action === 'extension-install')) {
            fail("Unexpected state for $name. Check the additional INI files.");
        }
    }
    foreach (glob("$enabled/10-*.ini") as $file) {
        $name = substr(basename($file), 3, -4);
        if (($rows[$name]['kind'] ?? null) !== 'prebuilt') {
            fail("Unknown prebuilt extension $name");
        }
    }
    exit;
}
if (strlen($request) > 4096 || ($mode !== 'select' && str_contains($request, ','))) {
    fail('Invalid extension selection');
}
$selection = $request === '' && $mode === 'select' ? [] : explode(',', $request);
$seen = [];
foreach ($selection as $value) {
    $name = $aliases[$value] ?? $value;
    if (isset($seen[$name])) {
        fail('Duplicate extension selection');
    }
    $seen[$name] = true;
    $row = $rows[$name] ?? null;
    if (!$row) {
        if (!packageName($value) || $mode === 'extension-uninstall') {
            fail('Expected a known extension name or a valid PIE vendor/package');
        }
        echo "pie $value\n";
        continue;
    }
    if ($row['kind'] === 'core' || (!$row['supported'] && $mode !== 'extension-uninstall')) {
        fail("Extension $name is locked or unavailable on this PHP release");
    }
    if (($mode === 'extension-uninstall' && !$row['removable'])
        || ($mode === 'extension-install' && $row['installed'])) {
        fail("Extension $name is already in the requested state or managed outside this instance");
    }
    echo $row['kind'] === 'pie' ? "pie {$row['pie']}\n" : "prebuilt $name\n";
}
PHP
}

php_check_mount() {
    local cid="$1" dir="$2" mount
    mount="$(docker inspect --type container --format \
        '{{range .Mounts}}{{if eq .Destination "/usr/local/etc/php/extensions-enabled"}}{{.Type}}|{{.Source}}|{{.RW}}{{end}}{{end}}' "$cid")" || return 1
    [[ $mount == "bind|$dir/conf/extensions-enabled|false" ]] ||
        { echo 'Missing or unexpected extension bind mount. Refresh the Compose template.' >&2; return 1; }
}

php_enable_file() {
    local enabled="$1" name="$2" directive=extension tmp
    [[ $name =~ ^[a-z][a-z0-9_-]*$ ]] || return 2
    if [[ $name == xdebug ]]; then directive=zend_extension; fi
    tmp="$(mktemp "$enabled/.new-XXXXXXXX")"
    if ! { printf '%s=%s.so\n' "$directive" "$name" > "$tmp" &&
        chmod 0644 "$tmp" && mv -fT -- "$tmp" "$enabled/10-$name.ini"; }; then
        rm -f -- "$tmp"
        return 1
    fi
}

php_toggle_prebuilt() (
    local action="$1" cid="$2" dir="$3" name="$4" reloading=0 packages
    local enabled="$dir/conf/extensions-enabled" save='' file="$dir/conf/extensions-enabled/10-$name.ini"
    [[ $name =~ ^[a-z][a-z0-9_-]*$ && ! -L $file && ( ! -e $file || -f $file ) ]] || exit 1
    packages="$(sed -n 's/^ARMILORE_PIE_PACKAGES=//p' "$dir/.env")"
    if [[ -f $file ]]; then
        save="$(mktemp "$enabled/.previous-XXXXXXXX")"
        cp -p -- "$file" "$save"
    fi
    restore_extension() {
        local code=$?
        trap - EXIT
        trap '' TERM INT
        if (( code != 0 )); then
            if [[ -n $save ]]; then mv -fT -- "$save" "$file"; else rm -f -- "$file"; fi
            if (( reloading )); then
                php_check_config "$cid" && php_reload "$cid" || echo '[rollback] failed to reload the restored PHP configuration' >&2
            fi
        elif [[ -n $save ]]; then
            rm -f -- "$save"
        fi
        exit "$code"
    }
    trap restore_extension EXIT
    trap 'exit 143' TERM INT
    if [[ $action == extension-install ]]; then
        php_enable_file "$enabled" "$name"
    else
        rm -- "$file"
    fi
    php_check_config "$cid"
    php_inventory verify "$cid" "$packages" "$action:$name"
    reloading=1
    php_reload "$cid" "$action" "$name"
)

php_change_extension() {
    local operation="$1" cid dir resolved kind value lock path
    cid="$(compose_container_id)"
    dir="$ARMILORE_DOCKER_APPS_DIR/$ARMILORE_INSTANCE_NAME"
    for path in "$ARMILORE_DOCKER_DIR" "$ARMILORE_DOCKER_APPS_DIR" "$dir" "$dir/conf" "$dir/conf/extensions-enabled"; do
        [[ -d $path && ! -L $path ]] || { echo 'Invalid extension directory. Upgrade the deployment first.' >&2; return 1; }
    done
    exec {lock}<"$dir"
    flock -n "$lock" || { echo 'An extension change is already in progress' >&2; return 1; }
    [[ -f $dir/.env && ! -L $dir/.env ]] || return 1
    php_check_mount "$cid" "$dir"
    resolved="$(php_inventory "$operation" "$cid" "${ARG_EXTENSION:?Missing extension}")"
    IFS=' ' read -r kind value <<< "$resolved"
    [[ $cid == "$(compose_container_id)" ]] || return 1
    case "$kind" in
        prebuilt) php_toggle_prebuilt "$operation" "$cid" "$dir" "$value" ;;
        pie) php_change_layer "$operation" "$cid" "$dir" "$value" ;;
        *) return 2 ;;
    esac
}
