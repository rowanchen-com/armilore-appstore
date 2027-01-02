#!/usr/bin/env bash
# Only the four declared flags may be configured. Never evaluate file contents.
set -euo pipefail

invalid() {
    echo "Invalid Memcached configuration: $1" >&2
    exit 2
}

if [[ ${1:-} != --check || ${2:-} != --stdin ]]; then
    exec < /etc/memcached/memcached.conf
fi

memory='' connections='' threads='' item=''
while read -r key value extra || [[ -n $key ]]; do
    case "$key" in
        ''|'#'*) continue ;;
    esac
    [[ -z $extra ]] || invalid 'expected a single value per option'
    case "$key" in
        -m) [[ -z $memory && $value =~ ^[1-9][0-9]{0,5}$ ]] || invalid '-m (MiB)'
            memory=$value ;;
        -c) [[ -z $connections && $value =~ ^[1-9][0-9]{1,5}$ ]] || invalid '-c (connections)'
            connections=$value ;;
        -t) [[ -z $threads && $value =~ ^[1-9][0-9]?$ ]] || invalid '-t (threads)'
            threads=$value ;;
        -I) [[ -z $item && $value =~ ^(512k|([1248]|16|32|64|128)m)$ ]] || invalid '-I (item size)'
            item=$value ;;
        *) invalid 'expected -m, -c, -t or -I' ;;
    esac
done
[[ -n $memory && -n $connections && -n $threads && -n $item ]] || invalid 'missing -m, -c, -t or -I'
# Memcached reserves five descriptors per worker. Leave room for both TCP
# listeners and the client slot required by its startup check.
(( connections >= 5 * threads + 4 )) || invalid 'connection limit too low for the worker count'
if [[ $item != 512k ]]; then
    (( ${item%m} * 2 <= memory )) || invalid 'item size exceeds half the memory limit'
fi
if [[ ${1:-} == --check ]]; then exit 0; fi
exec memcached -U 0 -m "$memory" -c "$connections" -t "$threads" -I "$item"
