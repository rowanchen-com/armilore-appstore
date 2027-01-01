#!/usr/bin/env bash
[[ $product == mongodb ]] || exit 2
source ../shared/scripts/service.sh
default_port=27017
executable=bin/mongod

mongo_platform() (
    source /etc/os-release
    case "${ID,,}:$VERSION_ID" in
        ubuntu:22.04|ubuntu:22.04.*) echo ubuntu2204 ;;
        ubuntu:24.04|ubuntu:24.04.*) echo ubuntu2404 ;;
        ubuntu:26.04|ubuntu:26.04.*) echo ubuntu2604 ;;
        debian:12|debian:12.*) echo debian12 ;;
        debian:13|debian:13.*) echo debian13 ;;
        rocky:9.*|almalinux:9.*)
            local minor="${VERSION_ID#*.}"
            minor="${minor%%.*}"
            [[ $minor =~ ^[0-9]+$ ]] && (( 10#$minor >= 3 )) || {
                echo "MongoDB requires Rocky Linux or AlmaLinux 9.3 or later in the 9.x series" >&2
                exit 2
            }
            echo rhel93 ;;
        rocky:10|rocky:10.*|almalinux:10|almalinux:10.*) echo rhel10 ;;
        *) echo "Unsupported MongoDB distribution $ID $VERSION_ID" >&2; exit 2 ;;
    esac
)

binary_record() {
    local key="$1"
    awk -F= -v key="$key" '$1==key{print $2; n++} END{if(n!=1)exit 1}' "versions/$ver/sources.ini" || {
        echo "No verified $product $ver package for $key" >&2; return 2; }
}

runtime_preflight() {
    [[ ${ARG_CACHE_SIZE_GB:-auto} =~ ^(auto|0\.25|0\.5|1|2|4|8|16)$ ]] || exit 2
    target="$arch-$(mongo_platform)"
    if [[ $arch == amd64 ]] && ! grep -qw avx /proc/cpuinfo; then echo "MongoDB requires AVX" >&2; exit 2; fi
    binary_record "mongosh-$arch" >/dev/null
    binary_record "$target" >/dev/null
    if (( !existing )); then
        IFS= read -r password || true
        [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
    fi
}

fetch_binary() {
    local record hash url tool
    record="$(binary_record "$1")"
    read -r hash url <<< "$record"
    [[ $url == https://* && $hash =~ ^[a-f0-9]+$ ]] || exit 2
    case ${#hash} in
        64) tool=sha256sum ;;
        128) tool=sha512sum ;;
        *) exit 2 ;;
    esac
    if [[ $url == https://github.com/* ]]; then url="$(armilore_raw_url "$url")"; fi
    curl -q --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 20 --retry 3 \
        --max-time 1800 "$url" -o "$bundle"
    printf '%s  %s\n' "$hash" "$bundle" | "$tool" -c -
    tar --no-same-owner --strip-components=1 -xzf "$bundle" -C "$2"
}

runtime_stage() {
    fetch_binary "$target" "$stage/runtime"
    mkdir "$stage/shell"
    fetch_binary "mongosh-$arch" "$stage/shell"
    cp -a "$stage/shell/bin/." "$stage/runtime/bin/"
    "$stage/runtime/bin/mongod" --version | grep -F "$ver"
    [[ -x $stage/runtime/bin/mongosh ]]
}

runtime_init() {
    cat > "$conf/mongod.conf" <<EOF
storage:
  dbPath: $data
EOF
    if [[ ${ARG_CACHE_SIZE_GB:-auto} != auto ]]; then
        printf '  wiredTiger:\n    engineConfig:\n      cacheSizeGB: %s\n' "$ARG_CACHE_SIZE_GB" >> "$conf/mongod.conf"
    fi
    cat >> "$conf/mongod.conf" <<EOF
net:
  bindIp: 127.0.0.1
  port: $port
  unixDomainSocket:
    pathPrefix: $service_dir/run
security:
  authorization: enabled
EOF
    (umask 077; printf '%s\n' "$password" > "$conf/admin.password")
    mongo_init=1
}

runtime_configure() {
    service_unit "$runtime/$executable --config $conf/mongod.conf"
}

mongo_query() {
    # Read from the inherited descriptor, even when mongosh runs as another user.
    local query="$1" init=""
    if [[ ${mongo_init:-0} == 1 ]]; then
        init='try { admin.createUser({user:"admin",pwd:secret,roles:["root"]}); } catch(e) {}'
    fi
    timeout 10 runuser -u "$account" -- env HOME="$data" "$runtime/bin/mongosh" --quiet --norc \
        --host 127.0.0.1 --port "$(<"$port_file")" --eval "
            const admin = db.getSiblingDB('admin');
            const secret = require('fs').readFileSync(0, 'utf8').trim();
            $init
            const result = admin.auth('admin', secret);
            if (result !== 1 && !result.ok) quit(1);
            $query" < "$conf/admin.password"
}

runtime_ready() {
    mongo_query 'if (admin.runCommand({ping:1}).ok !== 1) quit(1);' >/dev/null 2>&1
}

runtime_action() {
    case "$1" in
        backup) service_backup ;;
        restore) service_restore ;;
        stats) mongo_query 'printjson(admin.runCommand({listDatabases:1}));' ;;
        *) exit 2 ;;
    esac
}
service_action "$1"
