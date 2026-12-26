#!/usr/bin/env bash
detect_rhel_fpm_version() {
    [[ -x /usr/sbin/php-fpm ]] || return 1
    /usr/sbin/php-fpm -v 2>/dev/null | awk 'NR==1{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+/){split($i,a,"."); print a[1]"."a[2]; exit}}'
}

case "$1" in
    detect|inventory)
        versions=()
        state=stopped
        for bin in /usr/sbin/php-fpm*; do
            [[ -x $bin ]] || continue
            version="${bin##*php-fpm}"
            if [[ -z $version ]]; then
                version="$(detect_rhel_fpm_version || true)"
                [[ $version =~ ^[0-9]+\.[0-9]+$ ]] || continue
                if [[ -n ${ARMILORE_VERIFY_VERSION:-} && $version != "$ARMILORE_VERIFY_VERSION" ]]; then continue; fi
                socket="/run/php-fpm/www.sock"
                status=stopped
                if [[ -S $socket ]] && systemctl is-active --quiet php-fpm; then
                    status=running
                    state=running
                fi
            else
                [[ $version =~ ^[0-9]+\.[0-9]+$ ]] || continue
                if [[ -n ${ARMILORE_VERIFY_VERSION:-} && $version != "$ARMILORE_VERIFY_VERSION" ]]; then continue; fi
                socket="/run/php/php$version-fpm.sock"
                status=stopped
                if [[ -S $socket ]] && systemctl is-active --quiet "php$version-fpm"; then
                    status=running
                    state=running
                fi
            fi
            versions+=("$version")
            if [[ $1 == inventory ]]; then
                count="$("$bin" -m 2>/dev/null | grep -c '^[A-Za-z]' || true)"
                printf '%s\t%s\t%s\t%s\n' "$version" "$socket" "$count" "$status"
            fi
        done
        if [[ $1 == detect ]]; then
            if (( ${#versions[@]} == 0 )); then
                echo absent
            else
                IFS=,
                printf '%s\t%s\t\tunknown\n' "$state" "${versions[*]}"
            fi
        fi ;;
    install|versions)
        if [[ "$(armilore_pkg_family)" == "dnf" ]]; then
            native "$1" php-fpm php-fpm
        else
            native "$1" php-fpm ""
        fi ;;
    *)
        version="${ARG_VERSION:?}"
        [[ $version =~ ^[0-9]+\.[0-9]+$ ]] || exit 2
        if [[ -x "/usr/sbin/php-fpm$version" ]]; then
            bin="/usr/sbin/php-fpm$version"
            unit="php$version-fpm"
        elif [[ -x "/usr/sbin/php-fpm" ]]; then
            bin="/usr/sbin/php-fpm"
            unit="php-fpm"
        else
            echo "PHP-FPM $version binary not found" >&2
            exit 1
        fi
        case "$1" in
            test) "$bin" -t ;;
            modules) "$bin" -m ;;
            start|restart|reload) systemctl "$1" "$unit" ;;
            logs) journalctl -u "$unit" --no-pager -n 150 ;;
            *) exit 2 ;;
        esac ;;
esac
