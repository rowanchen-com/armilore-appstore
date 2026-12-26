#!/usr/bin/env bash
rules="$ARMILORE_SERVER_DIR/nginx-system/modsec"
audit="$ARMILORE_SERVER_DIR/nginx-system/audit.log"

test_system() {
    local auth_dir="$ARMILORE_SERVER_DIR/htpasswd"
    local web_grp
    web_grp="$(armilore_web_group)"
    if [[ -d $auth_dir ]]; then
        chgrp "$web_grp" "$auth_dir" 2>/dev/null || true
        chmod 0710 "$auth_dir"
        find "$auth_dir" -maxdepth 1 -type f -name '*.htpasswd' -exec chgrp "$web_grp" {} + 2>/dev/null || true
    fi
    /usr/sbin/nginx -t
    # Refuse a false success when a customized main config ignores both sites-enabled and conf.d.
    if [[ -d /etc/nginx/sites-enabled ]]; then
        /usr/sbin/nginx -T | grep -E '^[[:space:]]*include[[:space:]]+/etc/nginx/sites-enabled/\*(\.conf)?;' >/dev/null ||
            { echo 'Missing /etc/nginx/sites-enabled include' >&2; exit 1; }
    else
        /usr/sbin/nginx -T | grep -E '^[[:space:]]*include[[:space:]]+/etc/nginx/conf\.d/\*\.conf;' >/dev/null ||
            { echo 'Missing /etc/nginx/conf.d/*.conf include' >&2; exit 1; }
    fi
}

case "$1" in
    waf)
        test_system
        case "$(armilore_pkg_family)" in
            apt)
                apt-get update
                DEBIAN_FRONTEND=noninteractive apt-get install -y --no-remove libnginx-mod-http-modsecurity modsecurity-crs
                ;;
            dnf)
                dnf install -y nginx-mod-modsecurity mod_security_crs 2>/dev/null || \
                    { echo 'ModSecurity RPM packages are unavailable in the configured dnf repos (enable EPEL or use standalone Nginx).' >&2; exit 1; }
                ;;
            *)
                echo 'Unsupported Linux distribution for system ModSecurity package' >&2
                exit 1
                ;;
        esac
        bash ./scripts/prepare-rules.sh
        test_system
        systemctl reload nginx ;;
    waf-log) tail -n 200 "$audit" ;;
    rules) ls -1 /usr/share/modsecurity-crs/rules/*.conf 2>/dev/null || ls -1 /etc/httpd/modsecurity.d/activated_rules/*.conf 2>/dev/null || true ;;
    test) test_system ;;
    reload) test_system; systemctl reload nginx ;;
    *) native "$1" nginx nginx ;;
esac
