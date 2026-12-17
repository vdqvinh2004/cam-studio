#!/bin/sh
# Prefer --verify in release: it is offline and fails if the separate pack is absent or altered.
set -eu

sha=74594e8f4250680adf590507a306655a299935343583256f3b722c48a1bc1cb0
size=148398306
source=https://sources.debian.org/data/main/f/fluid-soundfont/3.1-5.3/FluidR3_GM.sf2

verify() {
    file=$1/FluidR3_GM.sf2
    [ -f "$file" ] && [ ! -L "$file" ] && [ "$(wc -c < "$file" | tr -d '[:space:]')" = "$size" ] || return 1
    digest=$(shasum -a 256 < "$file") || return 1
    [ "${digest%% *}" = "$sha" ]
}

if [ "$#" -ne 2 ]; then
    printf >&2 'Usage: %s --verify PACK_DIRECTORY | --fetch NEW_PACK_DIRECTORY\n' "$0"
    exit 2
fi
case $1 in
    --verify)
        verify "$2" && cmp -s "$(dirname "$0")/COPYING.FluidR3" "$2/COPYING.FluidR3" || {
            printf >&2 'Missing or unverified FluidR3 GM 3.1 pack or notice.\n'; exit 1;
        }
        ;;
    --fetch)
        case $2 in /*) folder=$2 ;; *) folder=$PWD/$2 ;; esac
        umask 077
        mkdir "$folder"
        trap 'rm -f "$folder/FluidR3_GM.sf2" "$folder/COPYING.FluidR3"; rmdir "$folder"' EXIT
        trap 'exit 1' HUP INT TERM
        curl --fail --silent --show-error --location --max-redirs 2 --proto '=https' --proto-redir '=https' \
            --connect-timeout 15 --max-time 900 --max-filesize "$size" --output "$folder/FluidR3_GM.sf2" "$source"
        verify "$folder" || { printf >&2 'Downloaded FluidR3 GM did not match the pin.\n'; exit 1; }
        cp "$(dirname "$0")/COPYING.FluidR3" "$folder/COPYING.FluidR3"
        trap - EXIT HUP INT TERM
        ;;
    *) exit 2 ;;
esac
