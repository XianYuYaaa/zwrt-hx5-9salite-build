#!/usr/bin/env bash
set -euo pipefail

echo "=== 1. Fetch exact ZWRT 4c7ede7 kernel configs & kconfig.pl ==="
rm -rf zwrt-cfg
mkdir -p zwrt-cfg
(
  cd zwrt-cfg
  git init -q
  git remote add origin https://github.com/fxfall/ZWRT.git
  git fetch --depth=1 origin 4c7ede70ee961d6922a77512deb83d6d262c13a4
  git checkout -q FETCH_HEAD -- scripts/kconfig.pl target/linux/generic/config-7.3 target/linux/zte/zx279133/config-7.3
)

echo "=== 2. Download Linux 7.3.7 kernel source ==="
if [ ! -d linux-7.3.7 ]; then
  curl -fSL -o linux-7.3.7.tar.xz https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.7.tar.xz || \
  curl -fSL -o linux-7.3.7.tar.xz https://www.kernel.org/pub/linux/kernel/v7.x/linux-7.3.7.tar.xz
  tar -xf linux-7.3.7.tar.xz
fi

echo "=== 3. Prepare kernel headers & match 704-byte struct module ==="
(
  cd linux-7.3.7
  perl ../zwrt-cfg/scripts/kconfig.pl + \
    ../zwrt-cfg/target/linux/generic/config-7.3 \
    ../zwrt-cfg/target/linux/zte/zx279133/config-7.3 > .config

  cat << 'EOF' >> .config
CONFIG_MODULES=y
CONFIG_MODULE_UNLOAD=y
CONFIG_SMP=y
CONFIG_PREEMPT=y
CONFIG_KALLSYMS=y
CONFIG_DEBUG_FS=y
CONFIG_BPF_SYSCALL=y
# CONFIG_PERF_EVENTS is not set
# CONFIG_MODULES_TREE_LOOKUP is not set
# CONFIG_CFI_CLANG is not set
# CONFIG_MODVERSIONS is not set
# CONFIG_MODULE_SIG is not set
# CONFIG_MODULE_STATS is not set
# CONFIG_MODULE_UNLOAD_TAINT_TRACKING is not set
# CONFIG_LOCALVERSION_AUTO is not set
CONFIG_LOCALVERSION=""
# CONFIG_TRACING is not set
# CONFIG_FTRACE is not set
# CONFIG_FUNCTION_TRACER is not set
# CONFIG_EVENT_TRACING is not set
# CONFIG_TRACEPOINTS is not set
# CONFIG_BPF_EVENTS is not set
# CONFIG_KPROBES is not set
# CONFIG_LIVEPATCH is not set
# CONFIG_LOCKDEP is not set
# CONFIG_PROVE_LOCKING is not set
# CONFIG_DEBUG_LOCK_ALLOC is not set
# CONFIG_DEBUG_SPINLOCK is not set
# CONFIG_DEBUG_MUTEXES is not set
# CONFIG_DEBUG_KOBJECT_RELEASE is not set
CONFIG_DEBUG_INFO_NONE=y
# CONFIG_DEBUG_INFO is not set
# CONFIG_DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT is not set
# CONFIG_DEBUG_INFO_BTF is not set
# CONFIG_DEBUG_INFO_BTF_MODULES is not set
# CONFIG_DYNAMIC_DEBUG is not set
# CONFIG_DYNAMIC_DEBUG_CORE is not set
# CONFIG_CONSTRUCTORS is not set
# CONFIG_GCOV_KERNEL is not set
# CONFIG_KASAN is not set
# CONFIG_KCSAN is not set
# CONFIG_UBSAN is not set
# CONFIG_MEM_ALLOC_PROFILING is not set
EOF

  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
  make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare -j"$(nproc)"
)

echo "=== 4. Build hx5_spifc_wake.ko ==="
make -C linux-7.3.7 ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- \
  M="$PWD/rescue-kmod" KBUILD_MODPOST_WARN=1 modules

echo "=== 5. Verify vermagic and exact 704-byte struct module size ==="
modinfo rescue-kmod/hx5_spifc_wake.ko
VERMAGIC=$(modinfo -F vermagic rescue-kmod/hx5_spifc_wake.ko | xargs)
echo "Built vermagic: [$VERMAGIC]"
if [ "$VERMAGIC" != "7.3.7 SMP preempt mod_unload aarch64" ]; then
  echo "ERROR: vermagic mismatch!"
  exit 1
fi

DEC_SZ=$(python3 - rescue-kmod/hx5_spifc_wake.ko << 'PYEOF'
import struct, sys
with open(sys.argv[1], "rb") as f:
    b = f.read()
e_shoff = struct.unpack_from("<Q", b, 40)[0]
e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", b, 58)
str_off = struct.unpack_from("<Q", b, e_shoff + e_shstrndx * e_shentsize + 24)[0]
for i in range(e_shnum):
    off = e_shoff + i * e_shentsize
    sh_name = struct.unpack_from("<I", b, off)[0]
    sh_size = struct.unpack_from("<Q", b, off + 32)[0]
    end = b.index(b"\x00", str_off + sh_name)
    name = b[str_off + sh_name:end].decode("ascii", "ignore")
    if name == ".gnu.linkonce.this_module":
        print(sh_size)
        sys.exit(0)
print(0)
PYEOF
)

echo "Built .gnu.linkonce.this_module size: ${DEC_SZ} bytes (target: 704 bytes)"
if [ "$DEC_SZ" != "704" ]; then
  echo "=== Active CONFIGs referenced in include/linux/module.h ==="
  grep -oE 'CONFIG_[A-Z0-9_]+' linux-7.3.7/include/linux/module.h | sort -u | while read -r c; do
    grep -E "^${c}=" linux-7.3.7/.config || true
  done
  exit 1
fi

echo "=== SUCCESS: hx5_spifc_wake.ko verified (704 bytes) ==="
