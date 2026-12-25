#!/usr/bin/env bash
source "$(dirname "$0")/layout.sh"
cd "$out"
sha256sum --quiet -c SHA256SUMS
stage=$(mktemp -d "$work/update.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/boot" "$update"
cp zImage "${dtbs[@]}" "$stage/boot/"
# Older extlinux menus name the former radio overlay explicitly.
for suffix in radio rtl8211-radio radio-wlwake hdmi-camera-{fusb302,stusb1600}-radio-wlwake-rtc \
              rgb2-gt9147-camera-fusb302-radio-rtc mipi-ft5206-camera-fusb302-radio-rtc; do
    old="$board-$suffix.dtb"
    cp "$stage/boot/${old/-radio/}" "$stage/boot/$old"
done
cp kernel.release "$repo/VERSION" "$stage/"
tar -xzf modules.tar.gz -C "$stage"
test -s "$stage/lib/modules/$(cat kernel.release)/modules.dep"
bash "$repo/scripts/firmware.sh" "$stage"
name="$tag-update.tar.gz"
(cd "$stage" && find boot lib usr VERSION kernel.release -type f -print0 | sort -z | xargs -0 sha256sum > CHECKSUMS)
tar -czf "$update/$name.part" -C "$stage" .
mv -f "$update/$name.part" "$update/$name"
(cd "$update" && sha256sum "$name" > SHA256SUMS && sha256sum -c SHA256SUMS)
