#!/usr/bin/env bash
set -euo pipefail

# Read the manifest in the selected image, including for a stopped deployment.
# Neither the panel host nor the stock Nginx image needs a JSON processor.
web_modules() {
    local mode="$1" selection="${2:-}"
    [[ -n $module_dir ]] || return 2
    web_run luajit - "$mode" "$module_dir" "$conf" "$selection" <<'LUA'
package.cpath = "/usr/local/openresty/lualib/?.so;" .. package.cpath
local json = require "cjson"
local mode, dir, conf, selection = arg[1], arg[2], arg[3], arg[4]
local manifest = io.open(dir .. "/manifest.json")
if not manifest then
    -- Older images have Brotli and GeoIP2 built in. Retain the requested
    -- selection across a rollback without telling them to load missing DSOs.
    if mode == "migrate" then return end
    error("Upgrade to an image with a dynamic module manifest first")
end
local modules = json.decode(manifest:read("*a")).modules
manifest:close()
assert(type(modules) == "table" and #modules > 0, "Empty module manifest")
table.sort(modules, function(a, b) return a.load_order < b.load_order end)
local loaded, pending = {}, {}
if mode == "list" then
    local file = io.open(conf .. "/modules-enabled/armilore.conf")
    if file then
        for line in file:lines() do
            local path = line:match("^load_module ([^;]+);$")
            if path then loaded[path] = true end
        end
        file:close()
    end
else
    for name in selection:gmatch("[^,]+") do pending[name] = true end
end
local result = {}
for _, m in ipairs(modules) do
    assert(m.build_mode == "dynamic" and #m.files > 0, "Invalid module entry")
    local count, status = 0, "ready"
    for _, filename in ipairs(m.files) do
        assert(filename:match("^ngx_[a-z0-9_]+%.so$"), "Invalid module filename")
        local path = dir .. "/" .. filename
        local so = io.open(path, "rb")
        if not so or so:read(4) ~= "\127ELF" then status = "failed" end
        if so then so:close() end
        if loaded[path] then count = count + 1 end
        if pending[m.name] then
            assert(status == "ready", "Missing module file: " .. path)
            print("load_module " .. path .. ";")
        end
    end
    pending[m.name] = nil
    if count > 0 and count < #m.files then status = "failed" end
    result[#result+1] = {
        name=m.name, build_mode=m.build_mode, files=m.files, description=m.description,
        enabled=count == #m.files, status=status
    }
end
assert(not next(pending), "Selected module is absent from the image manifest")
if mode == "list" then print(json.encode(result)) end
LUA
}

web_stage_modules() {
    local file="$conf/modules-enabled/armilore.conf" selection='ngx_brotli,geoip2' mode=migrate
    local module seen=',' names=()
    if [[ -f $file ]]; then
        grep -qx '# Managed by Armilore' "$file" && grep -q '^# modules=' "$file" || return 1
        selection="$(sed -n 's/^# modules=//p' "$file")"
    fi
    case "$action" in
        install) selection="${ARG_MODULES-$selection}"; mode=apply ;;
        modules-apply) selection="${ARG_MODULES?Missing module selection}"; mode=apply ;;
    esac
    if [[ -n $selection ]]; then
        [[ $selection =~ ^[a-z0-9_]+(,[a-z0-9_]+)*$ ]] || return 2
        IFS=, read -ra names <<<"$selection"
    fi
    for module in "${names[@]}"; do
        case "$module" in
            ngx_brotli|geoip2|rtmp|web_dav|http_substitutions_filter) ;;
            *) echo "Unsupported module: $module" >&2; return 2 ;;
        esac
        [[ $seen != *",$module,"* ]] || return 2
        seen+="$module,"
    done
    brotli=off
    if [[ $seen == *,ngx_brotli,* ]]; then brotli=on; fi
    printf '# Managed by Armilore\n# modules=%s\n' "$selection" >"$web_stage/armilore.conf"
    web_modules "$mode" "$selection" >>"$web_stage/armilore.conf"
}
