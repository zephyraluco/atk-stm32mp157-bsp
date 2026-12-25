#!/usr/bin/env bash
# Apply overlays before packaging so U-Boot receives a validated complete tree.
source "$(dirname "$0")/layout.sh"
linux=$1
stage=$(mktemp -d "$work/overlays.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
for src in "$repo"/dts/overlays/*.dtso; do
    name=$(basename "$src" .dtso)
    cpp -nostdinc -undef -D__DTS__ -x assembler-with-cpp -I "$linux/include" \
        -I "$repo/dts" "$src" | dtc -@ -I dts -O dtb -o "$stage/$name.dtbo" -
done
for i in "${!profile_dtbs[@]}"; do
    read -ra names <<< "${profile_layers[i]}"
    args=()
    for name in "${names[@]}"; do
        args+=("$stage/$name.dtbo")
    done
    fdtoverlay -i "$out/${profile_bases[i]}" -o "$stage/${profile_dtbs[i]}" "${args[@]}"
done
(cd "$stage" && python3 "$repo/scripts/check_board.py" "${profile_dtbs[@]}")
for file in "${profile_dtbs[@]}"; do
    cp "$stage/$file" "$out/"
done
