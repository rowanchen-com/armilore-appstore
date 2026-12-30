#!/usr/bin/env bash
source ../shared/scripts/service.sh
case "$product" in
    memcached) default_port=11211; executable=bin/memcached ;;
    redis|valkey) default_port=6379; executable="bin/$product-server" ;;
    *) exit 2 ;;
esac
runtime_preflight() {
    if [[ $1 == install && $existing == 0 ]]; then
        memory="${ARG_MEMORY:-256}"
        [[ $memory =~ ^[1-9][0-9]{0,5}$ ]] || exit 2
        if [[ $product == memcached ]]; then
            [[ ${ARG_THREADS:-4} =~ ^(1|2|4|8|16)$ ]] || exit 2
            [[ ${ARG_MAX_CONNECTIONS:-1024} =~ ^(256|512|1024|2048|4096)$ ]] || exit 2
        else
            [[ ${ARG_MAXMEMORY_POLICY:-noeviction} =~ ^(noeviction|volatile-lru|allkeys-lru|allkeys-lfu)$ ]] || exit 2
            IFS= read -r password || true
            [[ $password =~ ^[A-Za-z0-9_!@%+=.:-]{12,100}$ ]] || exit 2
            [[ ${ARG_PERSISTENCE:-aof} =~ ^(aof|rdb)$ ]] || exit 2
        fi
    fi
}
runtime_stage() { source_stage; }

runtime_init() {
    if [[ $product == memcached ]]; then
        printf 'MEMORY=%s\nPORT=%s\nTHREADS=%s\nMAX_CONNECTIONS=%s\n' \
            "$memory" "$port" "${ARG_THREADS:-4}" "${ARG_MAX_CONNECTIONS:-1024}" > "$conf/memcached.env"
        return
    fi
    local aof=no
    if [[ ${ARG_PERSISTENCE:-aof} == aof ]]; then aof=yes; fi
    umask 077
    cat > "$conf/$product.conf" <<EOF
bind 127.0.0.1
protected-mode yes
port $port
dir $data
dbfilename dump.rdb
appendonly $aof
appendfsync everysec
save 900 1 300 10 60 10000
maxmemory ${memory}mb
maxmemory-policy ${ARG_MAXMEMORY_POLICY:-noeviction}
requirepass "$password"
daemonize no
logfile ""
EOF
    chgrp "$account" "$conf/$product.conf"
    chmod 0640 "$conf/$product.conf"
    umask 022
}

cache_cli() {
    local pass
    pass="$(awk '$1 == "requirepass" {gsub(/"/,"",$2); pw=$2} END{print pw}' "$conf/$product.conf")"
    REDISCLI_AUTH="$pass" VALKEYCLI_AUTH="$pass" timeout 8 "$runtime/bin/$product-cli" --raw \
        -h 127.0.0.1 -p "$(<"$port_file")" "$@"
}
runtime_configure() {
    if [[ $product == memcached ]]; then
        unit_environment="Environment=THREADS=4 MAX_CONNECTIONS=1024
EnvironmentFile=$conf/memcached.env"
        service_unit "$runtime/$executable -l 127.0.0.1 -U 0 -m \$MEMORY -p \$PORT -t \$THREADS -c \$MAX_CONNECTIONS"
    else
        service_unit "$runtime/$executable $conf/$product.conf"
    fi
}
memcached_request() {
    local request="$1" p
    p="$(<"$port_file")"
    [[ $p =~ ^[1-9][0-9]{0,4}$ ]] || return 1
    timeout 4 bash -c 'exec 3<>"/dev/tcp/127.0.0.1/$1"; printf "%s\r\nquit\r\n" "$2" >&3; cat <&3' _ "$p" "$request"
}
runtime_ready() {
    if [[ $product == memcached ]]; then
        [[ $(memcached_request version) == VERSION* ]]
    else
        [[ $(cache_cli PING) == PONG ]]
    fi
}
runtime_action() {
    case "$1" in
        backup) service_backup ;;
        restore) [[ $product != memcached ]] || exit 2; service_restore ;;
        stats)
            if [[ $product == memcached ]]; then memcached_request stats
            else cache_cli INFO memory; cache_cli INFO persistence; cache_cli INFO keyspace; fi ;;
        save)
            [[ $product != memcached ]]
            [[ $(cache_cli BGSAVE) == 'Background saving started'* ]] ;;
        *) exit 2 ;;
    esac
}
service_action "$1"
