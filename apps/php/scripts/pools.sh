#!/usr/bin/env bash
valid_pool_name() {
    local name="$1"
    [[ $name =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || return 1
    [[ $name != www-data && $name != nobody && $name != root ]]
}

pool_file() {
    local ver="$1" pool="$2"
    valid_pool_name "$pool" || { echo "Invalid FastCGI pool name" >&2; exit 2; }
    printf '%s/etc/php-fpm.d/armilore-%s.conf\n' "$(php_dir "$ver")" "$pool"
}

pool_socket() {
    local ver="$1" pool="$2"
    valid_pool_name "$pool" || { echo "Invalid FastCGI pool name" >&2; exit 2; }
    printf '%s/run/pool-%s.sock\n' "$(php_dir "$ver")" "$pool"
}

pool_create() {
    local ver="$1" pool="$2" user="$3" workers="$4" uid dir file socket stage active=0 changed=0
    valid_pool_name "$pool" || exit 2
    [[ $user =~ ^[a-z_][a-z0-9_-]{0,30}$ && $user != www-data && $user != nobody && $user != root ]] || { echo 'Dedicated pool requires a non-system Linux account' >&2; exit 2; }
    uid="$(id -u "$user" 2>/dev/null || true)"
    [[ $uid =~ ^[0-9]+$ ]] && (( uid >= 1000 )) || { echo "Dedicated pool requires a regular Linux account: $user" >&2; exit 2; }
    id -g "$user" >/dev/null 2>&1 || { echo "Linux account has no primary group: $user" >&2; exit 2; }
    [[ $workers =~ ^[1-9][0-9]{0,3}$ ]] && (( workers <= 512 )) || exit 2
    dir="$(php_dir "$ver")"; file="$(pool_file "$ver" "$pool")"; socket="$(pool_socket "$ver" "$pool")"
    [[ -f "$dir/sbin/php-fpm" && -f "$dir/etc/php-fpm.conf" ]] || { echo 'PHP-FPM runtime is not installed' >&2; exit 2; }
    [[ ! -e "$file" && ! -L "$file" && ! -e "$socket" ]] || { echo "FastCGI pool already exists: $pool" >&2; exit 2; }
    systemctl is-active --quiet "$(php_unit "$ver")" && active=1
    stage="$(mktemp -d "$dir/etc/.pool-XXXXXXXX")"
    rollback_pool() {
        if (( changed )); then
            [[ -f "$stage/old" ]] && mv -f -- "$stage/old" "$file" || rm -f -- "$file"
            (( active )) && systemctl reload "$(php_unit "$ver")" || true
        fi
        rm -f -- "$stage/new" "$stage/old"; rmdir "$stage" 2>/dev/null || true
    }
    trap rollback_pool EXIT INT TERM
    cat > "$stage/new" <<EOF
[$pool]
user = $user
group = $user
listen = $socket
listen.owner = www-data
listen.group = www-data
listen.mode = 0660
pm = ondemand
pm.max_children = $workers
pm.process_idle_timeout = 10s
pm.max_requests = 1000
security.limit_extensions = .php
clear_env = yes
catch_workers_output = yes
EOF
    chmod 0644 "$stage/new"
    mv -f -- "$stage/new" "$file"; changed=1
    php_fpm_cmd "$ver" -t
    (( active )) && systemctl reload "$(php_unit "$ver")"
    if (( active )); then
        for _ in {1..50}; do [[ -S "$socket" ]] && break; sleep 0.1; done
        [[ -S "$socket" ]] || { echo 'FastCGI pool socket was not created' >&2; exit 1; }
    fi
    changed=0
    trap - EXIT INT TERM
    rm -rf -- "$stage"
    printf 'Created FastCGI pool %s for %s\nSocket: %s\n' "$pool" "$user" "$socket"
}

pool_update() {
    local ver="$1" pool="$2" user="$3" workers="$4" dir file socket stage active=0 changed=0 uid
    valid_pool_name "$pool" || exit 2
    [[ $user =~ ^[a-z_][a-z0-9_-]{0,30}$ && $user != www-data && $user != nobody && $user != root ]] || { echo 'Dedicated pool requires a non-system Linux account' >&2; exit 2; }
    uid="$(id -u "$user" 2>/dev/null || true)"
    [[ $uid =~ ^[0-9]+$ ]] && (( uid >= 1000 )) || { echo "Dedicated pool requires a regular Linux account: $user" >&2; exit 2; }
    id -g "$user" >/dev/null 2>&1 || { echo "Linux account has no primary group: $user" >&2; exit 2; }
    [[ $workers =~ ^[1-9][0-9]{0,3}$ ]] && (( workers <= 512 )) || exit 2
    dir="$(php_dir "$ver")"; file="$(pool_file "$ver" "$pool")"; socket="$(pool_socket "$ver" "$pool")"
    [[ -f "$file" && ! -L "$file" ]] || { echo "FastCGI pool not found: $pool" >&2; exit 2; }
    systemctl is-active --quiet "$(php_unit "$ver")" && active=1
    stage="$(mktemp -d "$dir/etc/.pool-update-XXXXXXXX")"
    rollback_pool_update() {
        if (( changed )); then
            [[ -f "$stage/old" ]] && mv -f -- "$stage/old" "$file"
            (( active )) && systemctl reload "$(php_unit "$ver")" || true
        fi
        rm -f -- "$stage/new" "$stage/old"; rmdir "$stage" 2>/dev/null || true
    }
    trap rollback_pool_update EXIT INT TERM
    cp -p -- "$file" "$stage/old"
    cat > "$stage/new" <<EOF
[$pool]
user = $user
group = $user
listen = $socket
listen.owner = www-data
listen.group = www-data
listen.mode = 0660
pm = ondemand
pm.max_children = $workers
pm.process_idle_timeout = 10s
pm.max_requests = 1000
security.limit_extensions = .php
clear_env = yes
catch_workers_output = yes
EOF
    chmod 0644 "$stage/new"
    mv -f -- "$stage/new" "$file"; changed=1
    php_fpm_cmd "$ver" -t
    (( active )) && systemctl reload "$(php_unit "$ver")"
    if (( active )); then
        for _ in {1..50}; do [[ -S "$socket" ]] && break; sleep 0.1; done
        [[ -S "$socket" ]] || { echo 'FastCGI pool socket was not created' >&2; exit 1; }
    fi
    changed=0
    trap - EXIT INT TERM
    rm -rf -- "$stage"
    printf 'Updated FastCGI pool %s for %s\n' "$pool" "$user"
}

pool_remove() {
    local ver="$1" pool="$2" file active=0 stage changed=0
    valid_pool_name "$pool" || exit 2
    file="$(pool_file "$ver" "$pool")"
    [[ -f "$file" && ! -L "$file" ]] || { echo "FastCGI pool not found: $pool" >&2; exit 2; }
    systemctl is-active --quiet "$(php_unit "$ver")" && active=1
    stage="$(mktemp -d "$(dirname "$file")/.pool-remove-XXXXXXXX")"
    cp -p -- "$file" "$stage/old"
    rollback_pool_remove() {
        if (( changed )); then
            [[ -f "$stage/old" ]] && mv -f -- "$stage/old" "$file"
            (( active )) && systemctl reload "$(php_unit "$ver")" || true
        fi
        rm -f -- "$stage/old"; rmdir "$stage" 2>/dev/null || true
    }
    trap rollback_pool_remove EXIT INT TERM
    rm -f -- "$file"; changed=1
    if ! php_fpm_cmd "$ver" -t; then
        echo 'PHP-FPM configuration rejected pool removal' >&2
        exit 1
    fi
    (( active )) && systemctl reload "$(php_unit "$ver")"
    changed=0
    trap - EXIT INT TERM
    rm -rf -- "$stage"
    printf 'Removed FastCGI pool %s\n' "$pool"
}
