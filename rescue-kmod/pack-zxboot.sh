#!/usr/bin/env bash
set -euo pipefail

ITB_URL="https://github.com/XianYuYaaa/zwrt-hx5-9salite-build/releases/download/zwrt-20261227-b3bbdd6/zwrt-zte-zx279133-cmdc_hx5-9salite-initramfs.itb"
MKFW_URL="https://raw.githubusercontent.com/fxfall/ZWRT/b3bbdd69ff3f9d1de95e8ab4d20d217a054fbe67/target/linux/zte/mkfw/zte-onu-mkfw.py"

mkdir -p rescue-kmod/out
echo "=== 1. Downloading compiled Dec-27 initramfs.itb ==="
curl -fSL -o rescue-kmod/out/initramfs.itb "$ITB_URL"

echo "=== 2. Downloading official fxfall/ZWRT zte-onu-mkfw.py ==="
curl -fSL -o rescue-kmod/out/zte-onu-mkfw.py "$MKFW_URL"

echo "=== 3. Wrapping initramfs.itb with zxboot 0x99999999 header (slot-size 0x2000000) ==="
python3 rescue-kmod/out/zte-onu-mkfw.py \
  rescue-kmod/out/initramfs.itb \
  rescue-kmod/out/hx5-initramfs-zxboot.bin \
  --slot-size 0x2000000 \
  -v "ZWRT 20261227" \
  -p "CMDC HX5-9saLite"

echo "=== 4. Verifying output header & size ==="
ls -lh rescue-kmod/out/hx5-initramfs-zxboot.bin
xxd -l 64 rescue-kmod/out/hx5-initramfs-zxboot.bin || hexdump -C -n 64 rescue-kmod/out/hx5-initramfs-zxboot.bin

SIZE=$(stat -c%s rescue-kmod/out/hx5-initramfs-zxboot.bin)
if [ "$SIZE" -ge 33554432 ]; then
  echo "ERROR: image size $SIZE exceeds 32 MiB kernel0 slot!"
  exit 1
fi
echo "=== SUCCESS: hx5-initramfs-zxboot.bin ready ($SIZE bytes) ==="
