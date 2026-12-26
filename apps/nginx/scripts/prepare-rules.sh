#!/usr/bin/env bash
source ../shared/scripts/common.sh
base="$ARMILORE_SERVER_DIR/nginx-system"
rules="$base/modsec"
mkdir -p "$base" "$rules"
umask 077
work="$(mktemp -d "$base/.validation-XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
test -s /etc/modsecurity/crs/crs-setup.conf
test -s /usr/lib/nginx/modules/ngx_http_modsecurity_module.so
touch "$base/audit.log"
chown www-data:www-data "$base/audit.log"
chmod 0600 "$base/audit.log"
for mode in On DetectionOnly; do
    file="$work/armilore-$mode.modsec"
    cat > "$file" <<RULES
SecRuleEngine $mode
SecRequestBodyAccess On
SecResponseBodyAccess Off
SecAuditEngine RelevantOnly
SecAuditLogType Serial
SecAuditLogParts AHZ
SecAuditLog $base/audit.log
Include /etc/modsecurity/crs/crs-setup.conf
RULES
    for item in /usr/share/modsecurity-crs/rules/*.conf; do
        test -s "$item"
        printf 'Include %s\n' "$item" >> "$file"
    done
    cat > "$work/nginx.conf" <<CONF
include /etc/nginx/modules-enabled/*.conf;
pid $work/nginx.pid;
error_log stderr;
events {}
http {
    access_log off;
    server {
        listen 127.0.0.1:18089;
        modsecurity on;
        modsecurity_rules_file $file;
    }
}
CONF
    /usr/sbin/nginx -t -c "$work/nginx.conf"
done
for mode in On DetectionOnly; do
    mv "$work/armilore-$mode.modsec" "$rules/"
done
