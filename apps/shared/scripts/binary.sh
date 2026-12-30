#!/usr/bin/env bash
source ../shared/scripts/service.sh
case "$product" in
    mongodb) default_port=27017; executable=bin/mongod ;;
    clickhouse) default_port=8123; executable=usr/bin/clickhouse ;;
    elasticsearch|opensearch) default_port=9200; executable="bin/$product" ;;
    *) exit 2 ;;
esac

mongo_platform() (
    source /etc/os-release
    case "${ID,,}:$VERSION_ID" in
        ubuntu:22.04|ubuntu:22.04.*) echo ubuntu2204 ;;
        ubuntu:24.04|ubuntu:24.04.*) echo ubuntu2404 ;;
        debian:12|debian:12.*) echo debian12 ;;
        rocky:9.*|almalinux:9.*)
            local minor="${VERSION_ID#*.}"
            minor="${minor%%.*}"
            [[ $minor =~ ^[0-9]+$ ]] && (( 10#$minor >= 3 )) || {
                echo "MongoDB requires Rocky Linux or AlmaLinux 9.3 or later in the 9.x series" >&2
                exit 2
            }
            echo rhel93 ;;
        *) echo "Unsupported MongoDB distribution $ID $VERSION_ID" >&2; exit 2 ;;
    esac
)

binary_record() {
    local key="$1"
    awk -F= -v key="$key" '$1==key{print $2; n++} END{if(n!=1)exit 1}' "versions/$ver/sources.ini" || {
        echo "No verified $product $ver package for $key" >&2; return 2; }
}
runtime_preflight() {
    target="$arch"
    case "$product" in
        mongodb)
            [[ ${ARG_CACHE_SIZE_GB:-auto} =~ ^(auto|0\.25|0\.5|1|2|4|8|16)$ ]] || exit 2
            target="$arch-$(mongo_platform)"
            if [[ $arch == amd64 ]] && ! grep -qw avx /proc/cpuinfo; then echo "MongoDB requires AVX" >&2; exit 2; fi
            binary_record "mongosh-$arch" >/dev/null ;;
        clickhouse)
            if (( !existing )); then
                [[ ${ARG_MAX_MEMORY_MB:-auto} =~ ^(auto|256|512|1024|2048|4096|8192)$ ]] || exit 2
                [[ ${ARG_MAX_THREADS:-auto} =~ ^(auto|1|2|4|8|16|32)$ ]] || exit 2
                [[ ${ARG_LOG_LEVEL:-information} =~ ^(error|warning|information|debug)$ ]] || exit 2
                tcp="${ARG_TCP_PORT:-9000}"
                [[ $tcp =~ ^[1-9][0-9]{0,4}$ && $tcp != "$port" ]] && (( tcp <= 65535 )) || exit 2
                if command -v ss >/dev/null && [[ -n $(ss -H -ltn "sport = :$tcp") ]]; then
                    echo "Native TCP port $tcp is already in use" >&2
                    exit 2
                fi
            fi ;;
        opensearch|elasticsearch)
            if (( !existing )); then
                [[ ${ARG_CLUSTER_NAME:-armilore-$product} =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63}$ ]] || exit 2
                [[ ${ARG_NODE_NAME:-local} =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,63}$ ]] || exit 2
                heap="${ARG_HEAP:-1024}"
                [[ $heap =~ ^[1-9][0-9]{2,4}$ ]] && (( heap >= 512 && heap <= 31744 )) || exit 2
                if [[ $product == opensearch && ${ARG_ACCESS:-} != local-trusted ]]; then
                    echo 'Confirm that all local users are trusted before installing OpenSearch' >&2
                    exit 2
                fi
            fi ;;
    esac
    binary_record "$target" >/dev/null
    if (( !existing )) && [[ $product != opensearch ]]; then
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
    case "$product" in
        mongodb)
            mkdir "$stage/shell"
            fetch_binary "mongosh-$arch" "$stage/shell"
            cp -a "$stage/shell/bin/." "$stage/runtime/bin/"
            "$stage/runtime/bin/mongod" --version | grep -F "$ver"
            [[ -x $stage/runtime/bin/mongosh ]] ;;
        clickhouse) "$stage/runtime/$executable" client --version | grep -F "$ver" ;;
        opensearch|elasticsearch) [[ -x $stage/runtime/jdk/bin/java && -f $stage/runtime/config/jvm.options ]] ;;
    esac
}

search_init() {
    install -d -m 0750 -o "$account" -g "$account" "$conf/search"
    cp -a "$runtime/config/." "$conf/search/"
    mkdir -p "$conf/search/jvm.options.d"
    sed -i -E '/^-Xm[sx]/d' "$conf/search/jvm.options"
    sed -i "s|file=logs/|file=$service_dir/logs/|g; s|^-XX:HeapDumpPath=data$|-XX:HeapDumpPath=$data|; s|^-XX:ErrorFile=logs/|-XX:ErrorFile=$service_dir/logs/|" "$conf/search/jvm.options"
    printf '%s\n' "-Xms${heap}m" "-Xmx${heap}m" > "$conf/search/jvm.options.d/heap.options"
    cat > "$conf/search/$product.yml" <<EOF
cluster.name: "${ARG_CLUSTER_NAME:-armilore-$product}"
node.name: "${ARG_NODE_NAME:-local}"
path.data: $data
path.logs: $service_dir/logs
network.host: 127.0.0.1
http.port: $port
discovery.type: single-node
node.store.allow_mmap: false
EOF
    chown -R "$account:$account" "$conf/search"
    if [[ $product == elasticsearch ]]; then
        printf 'xpack.security.enabled: true\nxpack.security.autoconfiguration.enabled: false\n' >> "$conf/search/$product.yml"
        printf '%s\n' "$password" | runuser -u "$account" -- env ES_PATH_CONF="$conf/search" \
            "$runtime/bin/elasticsearch-keystore" add -xf bootstrap.password
        (umask 077; printf 'user = "elastic:%s"\n' "$password" > "$conf/client.curl")
    else
        printf 'plugins.security.disabled: true\n' >> "$conf/search/$product.yml"
        if [[ ! -e $conf/search/opensearch.keystore ]]; then
            runuser -u "$account" -- env OPENSEARCH_PATH_CONF="$conf/search" \
                "$runtime/bin/opensearch-keystore" create </dev/null
        fi
    fi
    chown -R "root:$account" "$conf/search"
    find "$conf/search" -type f -name "*.keystore" -exec chmod 0640 {} +
    chmod -R g+rX,o-rwx "$conf/search"
}

runtime_init() {
    case "$product" in
        mongodb)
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
            mongo_init=1 ;;
        clickhouse)
            local hash limits=""
            if [[ ${ARG_MAX_MEMORY_MB:-auto} != auto ]]; then
                limits+="<max_memory_usage>$((ARG_MAX_MEMORY_MB * 1024 * 1024))</max_memory_usage>"
            fi
            if [[ ${ARG_MAX_THREADS:-auto} != auto ]]; then
                limits+="<max_threads>$ARG_MAX_THREADS</max_threads>"
            fi
            hash="$(printf '%s' "$password" | sha256sum | cut -d' ' -f1)"
            (umask 077; printf 'user = "default:%s"\n' "$password" > "$conf/client.curl")
            cat > "$conf/config.xml" <<EOF
<clickhouse>
  <logger><level>${ARG_LOG_LEVEL:-information}</level><console>true</console></logger>
  <path>$data/</path><tmp_path>$data/tmp/</tmp_path>
  <user_files_path>$data/user_files/</user_files_path>
  <format_schema_path>$data/format_schemas/</format_schema_path>
  <access_control_path>$data/access/</access_control_path>
  <listen_host>127.0.0.1</listen_host>
  <http_port>$port</http_port><tcp_port>$tcp</tcp_port>
  <users_config>$conf/users.xml</users_config>
  <default_profile>default</default_profile><default_database>default</default_database>
</clickhouse>
EOF
            cat > "$conf/users.xml" <<EOF
<clickhouse>
  <profiles><default>$limits</default></profiles>
  <users><default>
    <password_sha256_hex>$hash</password_sha256_hex>
    <networks><ip>127.0.0.1</ip></networks>
    <profile>default</profile><quota>default</quota><access_management>1</access_management>
  </default></users>
  <quotas><default><interval><duration>3600</duration><queries>0</queries><errors>0</errors>
    <result_rows>0</result_rows><read_rows>0</read_rows><execution_time>0</execution_time>
  </interval></default></quotas>
</clickhouse>
EOF
            chgrp "$account" "$conf/users.xml"
            chmod 0640 "$conf/users.xml" ;;
        opensearch|elasticsearch) search_init ;;
    esac
}
runtime_configure() {
    case "$product" in
        mongodb) service_unit "$runtime/$executable --config $conf/mongod.conf" ;;
        clickhouse) service_unit "$runtime/$executable server --config-file=$conf/config.xml" ;;
        opensearch|elasticsearch)
            local env_name=ES_PATH_CONF
            if [[ $product == opensearch ]]; then env_name=OPENSEARCH_PATH_CONF; fi
            unit_environment="Environment=$env_name=$conf/search"
            service_unit "$runtime/$executable" ;;
    esac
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
local_http() {
    local -a auth=()
    if [[ $product != opensearch ]]; then auth=(-K "$conf/client.curl"); fi
    curl -q --noproxy '*' -fsS --max-time 5 "${auth[@]}" "http://127.0.0.1:$(<"$port_file")/$1"
}
runtime_ready() {
    case "$product" in
        mongodb) mongo_query 'if (admin.runCommand({ping:1}).ok !== 1) quit(1);' >/dev/null 2>&1 ;;
        clickhouse) [[ $(local_http '?query=SELECT%201' 2>/dev/null) == 1 ]] ;;
        *) local_http '_cluster/health?wait_for_status=yellow&timeout=2s' 2>/dev/null | grep -Eq '"status" *: *"(yellow|green)"' ;;
    esac
}
runtime_action() {
    case "$1" in
        backup) service_backup ;;
        restore) service_restore ;;
        stats)
            case "$product" in
                mongodb) mongo_query 'printjson(admin.runCommand({listDatabases:1}));' ;;
                clickhouse) local_http '?query=SELECT%20database%2Csum%28bytes_on_disk%29%20FROM%20system.parts%20WHERE%20active%20GROUP%20BY%20database' ;;
                *) local_http '_cluster/health?pretty'; local_http '_cat/indices?v' ;;
            esac ;;
        *) exit 2 ;;
    esac
}
service_action "$1"
