#!/usr/bin/env bash
# Install the same verified files into the complete and incremental images.
set -euo pipefail
cd "$(dirname "$0")/../firmware"
sha256sum --strict -c SHA256SUMS
for file in rtw88/rtw8723d_fw.bin rtl_bt/rtl8723ds_{fw,config}.bin; do
    install -Dm644 "$file" "$1/usr/lib/firmware/$file"
done
install -Dm644 realtek-copyright "$1/usr/share/doc/atk-firmware/copyright"
