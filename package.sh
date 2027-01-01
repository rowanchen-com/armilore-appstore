#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ $# -gt 1 || ( $# -eq 1 && ! -f $1 ) ]]; then
    echo 'Usage: bash package.sh [/absolute/path/to/ed25519.pem]' >&2
    exit 2
fi

# Validate source paths and references before copying or signing anything.
validator=(cargo run --locked --quiet --bin catalogcheck --)
if [[ -n ${ARMILORE_VERSION:-} ]]; then
    validator+=(--panel "$ARMILORE_VERSION")
fi
"${validator[@]}" ./apps

umask 077
mkdir -p dist
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT

cp -R apps "$stage/"
cp LICENSE "$stage/"
printf '%s\n' "$(date +%s)" > "$stage/apps/.revision"

# Normalize line endings across scripts, manifests and default configuration files
while IFS= read -r -d '' file; do
    sed -i 's/\r$//' "$file"
done < <(find "$stage/apps" -type f \( -name '*.sh' -o -name '*.yml' -o -name '*.yaml' -o -name '*.ini' -o -name '*.conf' -o -name '*.toml' -o -name '*.json' -o -name '*.md' \) -print0)

# Syntax-check all shell scripts and ensure executable bit
while IFS= read -r -d '' script; do
    chmod 755 "$script"
    bash -n "$script"
done < <(find "$stage/apps" -type f -name '*.sh' -print0)

tar -czf dist/store.tar.gz -C "$stage" apps LICENSE
echo "Built dist/store.tar.gz ($(du -h dist/store.tar.gz | cut -f1))"

if [[ $# -eq 1 ]]; then
    openssl pkeyutl -sign -rawin -inkey "$1" -in dist/store.tar.gz -out dist/store.sig
    openssl pkey -in "$1" -pubout -out dist/store.pub
    echo "Signed dist/store.sig and exported dist/store.pub"
fi
