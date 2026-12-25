#!/usr/bin/env bash
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
board=stm32mp157d-atk
tag=$(cat "$repo/VERSION")
[[ $tag =~ ^atk-v[1-9][0-9]*$ ]] || { echo "Invalid VERSION" >&2; exit 1; }
sources="$repo/sources"
configs="$repo/configs"
boot_dts="$repo/dts/boot"
output="$repo/output"
out="$output/artifacts/$tag"
flash="$output/flash"
update="$output/update"
work=${ATK_WORK:-${BUILD_DIR:-"$HOME/atk618-build"}}
mapfile -t modes < "$configs/board/modes"
dtbs=("$board.dtb")
for mode in "${modes[@]}"; do
    [[ $mode =~ ^rgb[0-9]+$ && -f "$repo/dts/$board-$mode.dts" ]] || exit 1
    dtbs+=("$board-$mode.dtb" "$board-$mode-gt9147.dtb" "$board-$mode-ft5206.dtb")
done
dtbs+=("$board-mipi-gt9147.dtb" "$board-mipi-ft5206.dtb")
for variant in rtl8211 rtl8211-hdmi camera dht11 ds18b20 spdif hdmi mipi stusb1600 fusb302; do
    dtbs+=("$board-$variant.dtb")
done
native_dtbs=("${dtbs[@]}")
profile_dtbs=()
profile_bases=()
profile_layers=()
while read -r base layers; do
    [[ -n $base && $base != \#* ]] || continue
    [[ $base =~ ^[a-z0-9-]+$ && $layers =~ ^[a-z0-9[:space:]]+$ ]] || exit 1
    prefix="$board"
    [[ $base == base ]] || prefix+="-$base"
    [[ " ${native_dtbs[*]} " == *" $prefix.dtb "* ]] || exit 1
    file="$prefix-${layers// /-}.dtb"
    [[ " ${dtbs[*]} " != *" $file "* ]] || exit 1
    profile_dtbs+=("$file")
    profile_bases+=("$prefix.dtb")
    profile_layers+=("$layers")
    dtbs+=("$file")
done < "$configs/board/profiles"
jobs=${JOBS:-$(nproc)}
export CROSS_COMPILE=${CROSS_COMPILE:-arm-linux-gnueabihf-}
mkdir -p "$work"
work=$(cd "$work" && pwd)

prepare_source() {
    local name=$1 zip="$sources/$1.zip" sum
    sum=$(sha256sum "$zip" | cut -d' ' -f1)
    if [[ ! -d $work/$name ]]; then
        unzip -q "$zip" -d "$work"
        echo "$sum" > "$work/$name/.atk-source"
    elif [[ $(cat "$work/$name/.atk-source" 2>/dev/null || true) != "$sum" ]]; then
        echo "Unrecognized source tree $work/$name. Choose another BUILD_DIR." >&2
        exit 1
    fi
}
