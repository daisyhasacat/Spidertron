#!/usr/bin/env bash
# Build an installable OpenMW ZIP. Usage: ./package.sh [version]
set -euo pipefail

if (( $# > 1 )) || [[ ${1:-} == *[!a-zA-Z0-9._-]* ]]; then
    printf 'Usage: %s [version]\n' "$0" >&2
    exit 2
fi

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
name="Spidertron${1:+-$1}.zip"
mkdir -p dist
temp_dir=$(mktemp -d "$PWD/dist/.package.XXXXXX")
temp_zip="$temp_dir/$name"
trap 'rm -f -- "$temp_zip"; rmdir -- "$temp_dir"' EXIT

release_files=(
    Spidertron.esp
    Spidertron.omwscripts
    animations/xbase_anim/sdm_va_sitting.kf
    meshes/spidertron
    scripts/spidertron
    textures/spidertron
)
for path in "${release_files[@]}"; do
    if [[ ! -e "$path" ]]; then
        printf 'Missing release file or directory: %s\n' "$path" >&2
        exit 1
    fi
done

zip -q -X -D -r "$temp_zip" "${release_files[@]}" -x '*/.*'
mv -f -- "$temp_zip" "dist/$name"
printf '%s\n' "$PWD/dist/$name"
