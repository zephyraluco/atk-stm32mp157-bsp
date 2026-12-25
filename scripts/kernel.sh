#!/usr/bin/env bash
source "$(dirname "$0")/layout.sh"
export ARCH=arm
name=linux-6.18-stm32mp-r1
prepare_source "$name"
cd "$work/$name"
# Reapply from the pinned sources, including on incremental builds.
for file in drivers/usb/dwc2/{core.h,platform.c} drivers/bus/simple-pm-bus.c; do
    unzip -p "$sources/$name.zip" "$name/$file" > "$file"
done
patch --batch --fuzz=0 -p1 < "$repo/patches/linux/atk-usb.patch"
dts=arch/arm/boot/dts/st
cp "$configs/linux/atk_defconfig" arch/arm/configs/
cp "$repo/dts/$board"*.dts* "$dts/"
targets=("${native_dtbs[@]/#/st/}")
for mode in "${modes[@]}" mipi; do
    base=$board-$mode
    for touch in gt9147 ft5206; do
        printf '// SPDX-License-Identifier: GPL-2.0-or-later OR BSD-3-Clause\n#include "%s.dts"\n#include "%s.dtsi"\n' \
            "$base" "$board-$touch" > "$dts/$base-$touch.dts"
    done
done
for dt in "${targets[@]}"; do
    entry="dtb-\$(CONFIG_MACH_STM32MP157) += ${dt#st/}"
    grep -Fxq "$entry" "$dts/Makefile" || echo "$entry" >> "$dts/Makefile"
done
cp "$repo/drivers/atk-ap3216c.c" drivers/iio/light/
light=drivers/iio/light/Makefile
grep -Fq 'atk-ap3216c.o' "$light" || echo 'obj-y += atk-ap3216c.o' >> "$light"
panel=drivers/gpu/drm/panel
cp "$repo/drivers/atk-hx8394.h" "$panel/"
hx="$panel/panel-himax-hx8394.c"
if ! grep -q 'alientek,atk-hx8394' "$hx"; then
    sed -i '/^static const struct of_device_id hx8394_of_match/i #include "atk-hx8394.h"' "$hx"
    sed -i '/^static const struct of_device_id hx8394_of_match/a\	{ .compatible = "alientek,atk-hx8394", .data = \&atk_desc },' "$hx"
fi
# TJA1042 uses the same single active-high STB line as TCAN1042.
can=drivers/phy/phy-can-transceiver.c
unzip -p "$sources/$name.zip" "$name/$can" > "$can"
sed -i '/^static const struct of_device_id can_transceiver_phy_ids/a\	{ .compatible = "nxp,tja1042", .data = \&tcan1042_drvdata },' "$can"
grep -q 'nxp,tja1042' "$can"
make -s atk_defconfig
bash "$repo/scripts/check-kernel.sh" .config
make -j"$jobs" DTC_FLAGS=-@ zImage modules "${targets[@]}"
stage=$(mktemp -d "$work/modules.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
make -s modules_install INSTALL_MOD_PATH="$stage" INSTALL_MOD_STRIP=1
release=$(make -s kernelrelease)
unlink "$stage/lib/modules/$release/build" 2>/dev/null || true
mkdir -p "$out"
printf "%s\n" "$release" > "$out/kernel.release"
cp arch/arm/boot/zImage .config "$out/"
for dt in "${targets[@]}"; do
    file=arch/arm/boot/dts/$dt
    [[ $(fdtget "$file" /chosen stdout-path) == serial0:115200n8 ]]
    [[ $(fdtget -tx "$file" /memory@c0000000 reg) == "c0000000 40000000" ]]
    for dev in serial0 mmc0 mmc1 ethernet0; do
        node=$(fdtget "$file" /aliases "$dev")
        [[ $(fdtget "$file" "$node" status) == okay ]]
    done
    cp "$file" "$out/"
done
bash "$repo/scripts/overlays.sh" "$PWD"
tar -C "$stage" -czf "$out/modules.tar.gz" lib
cd "$out"
sha256sum kernel.release zImage .config modules.tar.gz "${dtbs[@]}" > SHA256SUMS
echo "Linux $release, ${#dtbs[@]} DTBs -> $out"
