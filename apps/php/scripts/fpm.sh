#!/usr/bin/env bash
# Upgrade pre-monitoring pools inside the existing deployment transaction.
# The status listener is exclusively in the container's private filesystem.
php_prepare_status() {
    local pool="$dir/conf/php-fpm.d/www.conf"
    [[ ! -L $dir/conf && ! -L $dir/conf/php-fpm.d && ! -L $pool && -f $pool ]] || return 1
    if grep -Eq '^[[:space:]]*pm\.status_(path|listen)[[:space:]]*=' "$pool"; then
        return 0
    fi
    cp -p -- "$pool" "$php_stage/source-www"
    cp -p -- "$php_stage/source-www" "$php_stage/next-www"
    awk '
        { print }
        /^[[:space:]]*\[www\][[:space:]]*$/ {
            print "pm.status_path = /status"
            print "pm.status_listen = /root/armilore-fpm-status.sock"
            found++
        }
        END { if (found != 1) exit 1 }
    ' "$php_stage/source-www" > "$php_stage/next-www"
    cmp -s -- "$pool" "$php_stage/source-www" || return 1
    mv -T -- "$php_stage/source-www" "$php_stage/previous-www"
    mv -fT -- "$php_stage/next-www" "$pool"
}

# php-fpm -t may warn about an invalid php.ini yet return success. Check the
# mounted INI independently and keep the status endpoint out of public pools.
php_validate_settings() {
    local cid="$1" dir="$ARMILORE_DOCKER_APPS_DIR/$ARMILORE_INSTANCE_NAME" path mounts
    for path in "$ARMILORE_DOCKER_DIR" "$ARMILORE_DOCKER_APPS_DIR" "$dir" "$dir/conf" "$dir/conf/php-fpm.d" "$dir/logs"; do
        [[ -d $path && ! -L $path ]] || return 1
    done
    for path in "$dir/conf"/{php.ini,php-fpm.conf,php-fpm.d/*.conf} "$dir/logs"/{php-fpm,slow}.log; do
        [[ ! -L $path && ( ! -e $path || -f $path ) ]] || return 1
    done
    mounts="$(docker inspect --type container --format '{{json .Mounts}}' "$cid")" || return 1
    docker exec -i -e "FPM_MOUNTS=$mounts" -e "FPM_INSTANCE_DIR=$dir" \
        -e "FPM_SOCKET=$ARMILORE_DOCKER_DIR/run/php/$ARMILORE_INSTANCE_NAME/php-fpm.sock" "$cid" php -n <<'PHP'
<?php
$dir = getenv('FPM_INSTANCE_DIR');
$conf = "$dir/conf";
function requireSetting(bool $ok, string $message): void {
    if (!$ok) {
        file_put_contents('php://stderr', $message . "\n");
        exit(1);
    }
}
// Test the same files the workbench writes, including for custom Compose
// templates. No volume can expose the private status socket to the host.
$paths = [$conf, "$dir/logs", dirname(getenv('FPM_SOCKET'))];
$mounted = [];
foreach (json_decode(getenv('FPM_MOUNTS'), true, flags: JSON_THROW_ON_ERROR) as $mount) {
    $target = $mount['Destination'];
    requireSetting(!in_array($target, ['/', '/root', '/root/armilore-fpm-status.sock'], true),
        'Private status directory must be container-local');
    foreach ($paths as $path) {
        if ($target === $path) {
            requireSetting($mount['Type'] === 'bind' && $mount['Source'] === $path,
                'Expected a same-path FastCGI bind mount');
            $mounted[$path] = true;
        } else {
            requireSetting(!str_starts_with($target, "$path/"), 'Overlapping FastCGI bind mount');
        }
    }
}
requireSetting(count($mounted) === count($paths), 'Missing managed FastCGI bind mount');
requireSetting(getenv('PHPRC') === "$conf/php.ini"
    && getenv('PHP_INI_SCAN_DIR') === '/usr/local/etc/php/extensions.d:/usr/local/etc/php/extensions-enabled:/usr/local/etc/php/conf.d',
    'Unexpected PHP configuration path');
$ini = @parse_ini_file("$conf/php.ini", false, INI_SCANNER_RAW);
requireSetting(is_array($ini), 'Invalid php.ini syntax');
if (isset($ini['date.timezone'])) {
    requireSetting(in_array($ini['date.timezone'], DateTimeZone::listIdentifiers(DateTimeZone::ALL_WITH_BC), true),
        'Unknown PHP timezone');
}
if (isset($ini['error_reporting'])) {
    preg_match_all('/[a-z_][a-z0-9_]*/i', $ini['error_reporting'], $names);
    foreach ($names[0] as $name) {
        requireSetting(str_starts_with($name, 'E_') && defined($name), 'Unknown error_reporting constant');
    }
    $mask = @parse_ini_string('mask = ' . $ini['error_reporting'], false, INI_SCANNER_TYPED);
    requireSetting(is_array($mask) && is_numeric($mask['mask'] ?? null), 'Invalid error_reporting expression');
}
$global = @parse_ini_file("$conf/php-fpm.conf", true, INI_SCANNER_RAW);
requireSetting(is_array($global) && array_keys($global) === ['global']
    && ($global['global']['include'] ?? '') === "$conf/php-fpm.d/*.conf"
    && ($global['global']['error_log'] ?? '') === "$dir/logs/php-fpm.log",
    'Keep the global log and pool includes inside the instance');
$pool = @parse_ini_file("$conf/php-fpm.d/www.conf", true, INI_SCANNER_RAW);
requireSetting(is_array($pool) && array_keys($pool) === ['www']
    && ($pool['www']['listen'] ?? '') === getenv('FPM_SOCKET')
    && ($pool['www']['pm.status_path'] ?? '') === '/status'
    && ($pool['www']['pm.status_listen'] ?? '') === '/root/armilore-fpm-status.sock'
    && ($pool['www']['slowlog'] ?? '') === "$dir/logs/slow.log",
    'Keep the managed FastCGI socket, private status listener and slow log paths');
foreach (["$conf/php-fpm.conf", ...glob("$conf/php-fpm.d/*.conf")] as $file) {
    // FPM compares directive names case-insensitively. A second spelling
    // must not override a managed path accepted by the INI scanner above.
    $managed = match ($file) {
        "$conf/php-fpm.conf" => ['include', 'error_log'],
        "$conf/php-fpm.d/www.conf" => ['listen', 'pm.status_path', 'pm.status_listen', 'slowlog'],
        default => [],
    };
    $seen = [];
    foreach (file($file) as $line) {
        if (preg_match('/^\s*(include|error_log|pm\.status_(?:path|listen)|listen|slowlog)\s*=/i', $line, $matches)) {
            $name = strtolower($matches[1]);
            if (($name === 'listen' || $name === 'slowlog') && $file !== "$conf/php-fpm.d/www.conf") {
                continue;
            }
            requireSetting(in_array($name, $managed, true) && !isset($seen[$name]),
                "Unexpected or repeated FastCGI directive $name");
            $seen[$name] = true;
        }
        if ($file !== "$conf/php-fpm.d/www.conf") {
            requireSetting(!preg_match('/^\s*\[\s*www\s*\]/i', $line),
                'Only the Unix socket pool can provide status');
        }
    }
    requireSetting(count($seen) === count($managed), 'Missing managed FastCGI directive');
}
PHP
}

# Use the image's PHP CLI with no user INIs. All record parameters and the
# destination are fixed here. Never relay client-supplied scripts or URIs.
php_fpm_status() {
    local cid="$1" since="${2:-}"
    [[ $cid == "$(compose_container_id)" ]] || return 1
    docker exec -i -e "FPM_RELOAD_AFTER=$since" "$cid" php -n <<'PHP'
<?php
function record(int $type, string $data = ''): string {
    return pack('CCnnCC', 1, $type, 1, strlen($data), 0, 0) . $data;
}
function readBytes($stream, int $length): string {
    $data = '';
    while (strlen($data) < $length) {
        $chunk = fread($stream, $length - strlen($data));
        if ($chunk === false || $chunk === '') {
            throw new RuntimeException('Incomplete FastCGI response');
        }
        $data .= $chunk;
    }
    return $data;
}
$params = '';
foreach (['REQUEST_METHOD' => 'GET', 'SCRIPT_NAME' => '/status', 'PATH_INFO' => '/status',
    'SCRIPT_FILENAME' => '/status', 'REQUEST_URI' => '/status?json',
    'QUERY_STRING' => 'json', 'SERVER_PROTOCOL' => 'HTTP/1.1'] as $name => $value) {
    $params .= pack('CC', strlen($name), strlen($value)) . $name . $value;
}
$request = record(1, pack('nCxxxxx', 1, 0)) . record(4, $params) . record(4) . record(5);
function probe(string $request): ?array {
    $socket = @stream_socket_client('unix:///root/armilore-fpm-status.sock', $errno, $error, 1);
    if (!$socket) {
        return null;
    }
    stream_set_timeout($socket, 2);
    if (@fwrite($socket, $request) !== strlen($request)) {
        return null;
    }
    $response = '';
    for ($i = 0; $i < 32; ++$i) {
        $h = unpack('Cversion/Ctype/nid/nlength/Cpadding/Creserved', readBytes($socket, 8));
        if ($h['version'] !== 1 || $h['id'] !== 1 || $h['length'] + strlen($response) > 32768) {
            return null;
        }
        $body = readBytes($socket, $h['length']);
        readBytes($socket, $h['padding']);
        if ($h['type'] === 6) {
            $response .= $body;
        } elseif ($h['type'] === 3 && substr($body, 0, 5) === str_repeat("\0", 5)) {
            $content = explode("\r\n\r\n", $response, 2)[1] ?? '';
            $status = json_decode($content, true);
            return is_array($status) && ($status['pool'] ?? null) === 'www' ? $status : null;
        } else {
            return null;
        }
    }
    return null;
}
$since = getenv('FPM_RELOAD_AFTER');
$deadline = hrtime(true) + 8_000_000_000;
do {
    try {
        $status = probe($request);
        if ($status && ($status['start time'] ?? 0) > (int)$since) {
            echo json_encode($status, JSON_THROW_ON_ERROR), "\n";
            exit;
        }
    } catch (RuntimeException) {
        // A graceful restart can close an accepted connection mid-response.
    }
    if ($since === '') {
        break;
    }
    usleep(100000);
} while (hrtime(true) < $deadline);
file_put_contents('php://stderr', "The private FPM status listener did not confirm readiness\n");
exit(1);
PHP
}
