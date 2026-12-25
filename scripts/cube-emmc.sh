#!/usr/bin/env bash
source "$(dirname "$0")/layout.sh"
bash "$repo/scripts/verify.sh" --components
dtb=${DTB:-$board-hdmi.dtb}
[[ " ${dtbs[*]} " == *" $dtb "* && -f $out/$dtb ]] || {
    echo "Unknown DTB $dtb" >&2
    exit 1
}
stage=$(mktemp -d "$work/package.XXXXXXXX")
trap 'chmod -R u+rwX "$stage" && rm -rf -- "$stage"' EXIT
images="$stage/images"
mkdir -p "$images" "$stage/boot/extlinux"
cp "$out/firmware/tf-a-$board-usb.stm32" "$images/tf-a-usb.stm32"
cp "$out/firmware/tf-a-$board.stm32" "$images/tf-a-emmc.stm32"
cp "$out/firmware/fip.bin" "$configs/flash/FlashLayout_emmc.tsv" "$images/"
cp "$out/zImage" "${dtbs[@]/#/$out/}" "$stage/boot/"
sed "s/@DTB@/$dtb/" "$configs/flash/extlinux.conf" > "$stage/boot/extlinux/extlinux.conf"
menu="$stage/boot/extlinux/extlinux.conf"
# The explicitly selected DTB stays first. Automatic selection is opt-in.
args=$(grep '^    APPEND ' "$menu")
entry() {
    printf '\nLABEL %s\n    MENU LABEL %s\n    LINUX /zImage\n    %s\n%s\n' "$1" "$2" "$3" "$args"
}
{
    entry auto "Panel ID (no touch)" 'FDTDIR /'
    for file in "${dtbs[@]}"; do
        [[ $file != "$dtb" ]] || continue
        mode=${file%.dtb}
        mode=${mode#"$board"-}
        [[ $mode != "$board" ]] || mode=serial
        entry "$mode" "$mode" "FDT /$file"
    done
    # Repeat only the selected board, with full serial diagnostics.
    args=${args/loglevel=4/earlycon ignore_loglevel printk.time=1}
    entry debug "Debug UART4 ($dtb)" "FDT /$dtb"
} >> "$menu"
mkfs.ext4 -q -F -m 0 -L bootfs -O ^64bit,^metadata_csum,^orphan_file \
    -d "$stage/boot" "$images/bootfs.ext4" 64M

base="$work/ubuntu-systemd-armhf.tar.gz"
if [[ ! -s $base ]] || [[ -n $(find "$configs/packages" "$repo/scripts/rootfs.sh" \
    "$repo/scripts/provision.sh" "$repo/sources/ubuntu"/ubuntu-base-*.tar.gz -newer "$base" -print -quit) ]]; then
    bash "$repo/scripts/rootfs.sh"
fi
fakeroot bash "$repo/scripts/image.sh" "$base" "$stage"
cd "$images"
sha256sum *.tsv *.stm32 *.bin *.ext4 > SHA256SUMS
zip -q -1 "$stage/$board-emmc.zip" *.tsv *.stm32 *.bin *.ext4 SHA256SUMS
python3 "$repo/scripts/check_images.py" "$images" "$stage/$board-emmc.zip"
mkdir -p "$flash"
cp "$images"/* "$flash/"
cp "$stage/$board-emmc.zip" "$output/"
echo "VDD_CORE: fixed 1.35 V. Verify the physical rail before flashing (800 MHz capable)."
echo "STM32CubeProgrammer eMMC release: $output/$board-emmc.zip"
