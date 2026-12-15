#!/usr/bin/env bash
set -euo pipefail

WORK="${WORK:?WORK must be set}"
CLANG_DIR="${CLANG_DIR:?CLANG_DIR must be set}"
PAHOLE_DIR="${PAHOLE_DIR:-}"
DIST="${DIST:?DIST must be set}"
DISABLE_RUST="${DISABLE_RUST:-true}"
STRIP_MODULES="${STRIP_MODULES:-true}"

if [ -n "$PAHOLE_DIR" ] && [ -d "$PAHOLE_DIR/bin" ]; then
  export PATH="$PAHOLE_DIR/bin:$CLANG_DIR/bin:$PATH"
  export LD_LIBRARY_PATH="$PAHOLE_DIR/lib:${LD_LIBRARY_PATH:-}"
else
  export PATH="$CLANG_DIR/bin:$PATH"
fi

if command -v ccache >/dev/null 2>&1; then
  export CCACHE_MAXSIZE="4G"
  ccache -z || true
  CC_BIN="ccache clang"
else
  CC_BIN="clang"
fi
NPROC="$(nproc)"

KERNEL_SRC="$WORK/kernel-6.12"
OUT="$WORK/out"
DM="$WORK/device_modules"
VM="$WORK/vendor_modules"
STAGE_KO="$WORK/stage_ko"

mkdir -p "$OUT" "$DIST/dtb" "$DIST/logs" "$STAGE_KO"
STATUS_FILE="$DIST/logs/status.tsv"
: > "$STATUS_FILE"

COMMON_MAKE_FLAGS=(
  ARCH=arm64
  LLVM=1
  LLVM_IAS=1
  CROSS_COMPILE=aarch64-linux-gnu-
  CC="$CC_BIN"
  LD=ld.lld
  AR=llvm-ar
  NM=llvm-nm
  OBJCOPY=llvm-objcopy
  OBJDUMP=llvm-objdump
  STRIP=llvm-strip
)

record_status() {
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$STATUS_FILE"
}

echo "=== [1/8] Configure & Build Core GKI 6.12 Kernel ==="
make -C "$KERNEL_SRC" O="$OUT" "${COMMON_MAKE_FLAGS[@]}" gki_defconfig

if [ "$DISABLE_RUST" = "true" ]; then
  echo "Disabling CONFIG_RUST (keeping C ashmem implementation)..."
  "$KERNEL_SRC/scripts/config" --file "$OUT/.config" \
    -d CONFIG_RUST \
    -d CONFIG_RUST_INLINE_HELPERS \
    -d CONFIG_ASHMEM_RUST \
    -e CONFIG_ASHMEM
fi

echo "Enabling GKI wireless subsystem modules (from mgk_64_k612_defconfig for wlan_drv_gen4m_6789)..."
"$KERNEL_SRC/scripts/config" --file "$OUT/.config" \
  -m CONFIG_CFG80211 \
  -e CONFIG_NL80211_TESTMODE \
  -m CONFIG_MAC80211
make -C "$KERNEL_SRC" O="$OUT" "${COMMON_MAKE_FLAGS[@]}" olddefconfig

make -C "$KERNEL_SRC" O="$OUT" "${COMMON_MAKE_FLAGS[@]}" -j"$NPROC" Image Image.gz modules 2>&1 | tee "$DIST/logs/01_core_kernel.log"
KREL="$(cat "$OUT/include/config/kernel.release")"
echo "Built kernel release: $KREL"
cp -v "$OUT/arch/arm64/boot/Image.gz" "$DIST/Image.gz"
cp -v "$OUT/arch/arm64/boot/Image" "$DIST/Image"
record_status "core-kernel-6.12" "PASS" "$KREL"

echo "=== Installing kernel-headers (LineageOS prebuilt layout) ==="
HDR_STAGE="$DIST/kernel-headers"
mkdir -p "$HDR_STAGE/usr"
make -C "$KERNEL_SRC" O="$OUT" "${COMMON_MAKE_FLAGS[@]}" INSTALL_HDR_PATH="$HDR_STAGE/usr" headers_install >/dev/null
K_VER="$(awk -F'= ' '/^VERSION =/{print $2; exit}' "$KERNEL_SRC/Makefile")"
K_PATCH="$(awk -F'= ' '/^PATCHLEVEL =/{print $2; exit}' "$KERNEL_SRC/Makefile")"
K_SUB="$(awk -F'= ' '/^SUBLEVEL =/{print $2; exit}' "$KERNEL_SRC/Makefile")"
cat > "$HDR_STAGE/Makefile" <<EOF
VERSION = ${K_VER:-6}
PATCHLEVEL = ${K_PATCH:-12}
SUBLEVEL = ${K_SUB:-0}

headers_install:
	@mkdir -p \$(O)/usr
	@rsync -mrq \$(shell pwd)/* \$(O)/

all:
	@true
EOF

# Collect core in-tree .ko modules
mkdir -p "$STAGE_KO/core"
find "$OUT" -name '*.ko' -exec cp -f {} "$STAGE_KO/core/" \;
echo "Core GKI .ko count: $(find "$STAGE_KO/core" -name '*.ko' | wc -l)"

echo "=== [2/8] Build X6837 Device Modules (android_kernel_devices_modules-6.12) ==="
mkdir -p "$STAGE_KO/device_modules"
if make -C "$KERNEL_SRC" O="$OUT" "${COMMON_MAKE_FLAGS[@]}" \
    KCFLAGS="-Wno-error" \
    M="$DM" DM="$DM" KS="$KERNEL_SRC" \
    -j"$NPROC" modules 2>&1 | tee "$DIST/logs/02_device_modules.log"; then
  find "$DM" -name '*.ko' -exec cp -f {} "$STAGE_KO/device_modules/" \;
  DM_COUNT="$(find "$STAGE_KO/device_modules" -name '*.ko' | wc -l)"
  record_status "device_modules-6.12" "PASS" "${DM_COUNT} modules"
else
  record_status "device_modules-6.12" "FAIL" "see logs/02_device_modules.log"
  exit 1
fi

build_vendor_mod() {
  local name="$1"
  local logfile="$2"
  local moddir="$3"
  local extra_kcflags="$4"
  shift 4
  echo "=== Building vendor module: $name ($moddir) ==="
  mkdir -p "$STAGE_KO/$name"
  set +e
  make -C "$KERNEL_SRC" O="$OUT" "${COMMON_MAKE_FLAGS[@]}" \
    KCFLAGS="-Wno-error ${extra_kcflags}" \
    M="$moddir" "$@" \
    -j"$NPROC" modules 2>&1 | tee "$DIST/logs/$logfile"
  local rc="${PIPESTATUS[0]}"
  set -e
  if [ "$rc" -eq 0 ]; then
    find "$moddir" -name '*.ko' -exec cp -f {} "$STAGE_KO/$name/" \;
    local cnt
    cnt="$(find "$STAGE_KO/$name" -name '*.ko' | wc -l)"
    record_status "$name" "PASS" "${cnt} modules"
  else
    record_status "$name" "FAIL" "rc=$rc (see logs/$logfile)"
  fi
}

echo "=== Applying Linux 6.12 compatibility patches for vendor connectivity modules ==="
# 1. Fix missing void return type in dvfsrc-exp.h (breaks C99+ / Clang 19 in gen4m gl_plat.c)
sed -i 's/^static inline mtk_dvfsrc_thernal_notify(/static inline void mtk_dvfsrc_thernal_notify(/' \
  "$DM/drivers/misc/mediatek/include/mt-plat/dvfsrc-exp.h"

# 2. Linux 6.4+ removed THIS_MODULE arg from class_create()
sed -i 's/class_create(THIS_MODULE, "wmtWifi")/class_create("wmtWifi")/' \
  "$VM/connectivity/wlan/adaptor/wmt_cdev_wifi.c"
sed -i 's/class_create(THIS_MODULE, FM_NAME)/class_create(FM_NAME)/' \
  "$VM/connectivity/fmradio/core/fm_module.c"

# 3. Linux 6.11+ platform_driver.remove returns void
python3 - "$VM/connectivity/fmradio/core/fm_module.c" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
old = """static signed int mt_fm_remove(struct platform_device *pdev)
{
\tWCN_DBG(FM_NTC | MAIN, "%s\\n", __func__);

\tfm_mod_destroy(g_fm);
\tg_fm = NULL;
\treturn 0;
}"""
new = """static void mt_fm_remove(struct platform_device *pdev)
{
\tWCN_DBG(FM_NTC | MAIN, "%s\\n", __func__);

\tfm_mod_destroy(g_fm);
\tg_fm = NULL;
}"""
assert old in txt, "mt_fm_remove pattern not found"
p.write_text(txt.replace(old, new, 1))
PYEOF

# 4. Drop hardcoded -Werror in gen4m/Kbuild.main (avoids unused variable error in gl_plat.c)
sed -i 's/-Werror\b//g' "$VM/connectivity/wlan/core/gen4m/Kbuild.main"

# 5. Add missing MTK_SIP_KERNEL_FM_CONTROL definition for fmradio_drv
if ! grep -q "MTK_SIP_KERNEL_FM_CONTROL" "$DM/include/linux/soc/mediatek/mtk_sip_svc.h"; then
  sed -i 's|^#endif /\* __MTK_SIP_SVC_H \*/|#define MTK_SIP_KERNEL_FM_CONTROL MTK_SIP_SMC_CMD(0x538)\n#endif /* __MTK_SIP_SVC_H */|' \
    "$DM/include/linux/soc/mediatek/mtk_sip_svc.h"
  grep -q "MTK_SIP_KERNEL_FM_CONTROL" "$DM/include/linux/soc/mediatek/mtk_sip_svc.h" || \
    sed -i '$i #define MTK_SIP_KERNEL_FM_CONTROL MTK_SIP_SMC_CMD(0x538)' \
    "$DM/include/linux/soc/mediatek/mtk_sip_svc.h"
fi

DM_SYMVERS="$DM/Module.symvers"
WMT_SYMVERS="$VM/connectivity/common/Module.symvers"
WLAN_ADAPTOR_SYMVERS="$VM/connectivity/wlan/adaptor/Module.symvers"
MTK_INC_FLAGS="-I$DM/drivers/misc/mediatek/include -I$DM/drivers/misc/mediatek/include/mt-plat"

echo "=== [3/8] Build Vendor GPU: Mali r54p1 (mali_kbase_mt6789) ==="
build_vendor_mod "gpu_mali_r54p1" "03_gpu_mali_r54p1.log" \
  "$VM/gpu/gpu_mali/mali_avalon/mali-r54p1/drivers/gpu/arm/midgard" \
  "" \
  DEVICE_MODULES_PATH="$DM" \
  KBUILD_EXTRA_SYMBOLS="$DM_SYMVERS"

echo "=== [4/8] Build Vendor Connectivity: WMT Core (wmt_drv) ==="
build_vendor_mod "conn_wmt_drv" "04_conn_wmt_drv.log" \
  "$VM/connectivity/common" \
  "" \
  DEVICE_MODULES_PATH="$DM" \
  KBUILD_EXTRA_SYMBOLS="$DM_SYMVERS"

echo "=== [5/8] Build Vendor Connectivity: GPS (gps_drv_stp) ==="
EXTRA_GPS="$DM_SYMVERS"
[ -f "$WMT_SYMVERS" ] && EXTRA_GPS="$EXTRA_GPS $WMT_SYMVERS"
build_vendor_mod "conn_gps_stp" "05_conn_gps_stp.log" \
  "$VM/connectivity/gps/gps_stp" \
  "" \
  DEVICE_MODULES_PATH="$DM" \
  KBUILD_EXTRA_SYMBOLS="$EXTRA_GPS"

echo "=== [6/8] Build Vendor Connectivity: Wi-Fi Adaptor + Gen4m (MT6789) ==="
EXTRA_WLAN="$DM_SYMVERS"
[ -f "$WMT_SYMVERS" ] && EXTRA_WLAN="$EXTRA_WLAN $WMT_SYMVERS"
build_vendor_mod "conn_wlan_adaptor" "06a_conn_wlan_adaptor.log" \
  "$VM/connectivity/wlan/adaptor" \
  "$MTK_INC_FLAGS" \
  TOP="$WORK" \
  CONNAC_VER="1_0" \
  MODULE_NAME="wmt_chrdev_wifi" \
  KERNEL_OUT="$OUT" \
  KBUILD_EXTRA_SYMBOLS="$EXTRA_WLAN"

EXTRA_GEN4M="$EXTRA_WLAN"
[ -f "$WLAN_ADAPTOR_SYMVERS" ] && EXTRA_GEN4M="$EXTRA_GEN4M $WLAN_ADAPTOR_SYMVERS"
build_vendor_mod "conn_wlan_gen4m_6789" "06b_conn_wlan_gen4m_6789.log" \
  "$VM/connectivity/wlan/core/gen4m" \
  "$MTK_INC_FLAGS" \
  TOP="$WORK" \
  DEVICE_MODULES_PATH="$DM" \
  SEGMENT="SP" \
  MODULE_NAME="wlan_drv_gen4m_6789" \
  KERNEL_OUT="$OUT" \
  KBUILD_EXTRA_SYMBOLS="$EXTRA_GEN4M"

echo "=== [7/8] Build Vendor Connectivity: Bluetooth WMT (bt_drv_6789) & FM Radio ==="
build_vendor_mod "conn_bt_wmt" "07a_conn_bt_wmt.log" \
  "$VM/connectivity/bt/mt66xx/wmt" \
  "$MTK_INC_FLAGS" \
  TOP="$WORK" \
  DEVICE_MODULES_PATH="$DM" \
  BT_PLATFORM="6789" \
  TARGET_BUILD_VARIANT="user" \
  KERNEL_OUT="$OUT" \
  KBUILD_EXTRA_SYMBOLS="$EXTRA_WLAN"

build_vendor_mod "conn_fmradio" "07b_conn_fmradio.log" \
  "$VM/connectivity/fmradio" \
  "-I$DM/include $MTK_INC_FLAGS" \
  TOP="$WORK" \
  KERNEL_OUT="$OUT" \
  KBUILD_EXTRA_SYMBOLS="$EXTRA_WLAN"

echo "=== [8/8] Compile X6837 DTB/DTBO & Package Modules + modules.load ==="
DTS_DIR="$DM/arch/arm64/boot/dts/mediatek"
if dtc -@ -I dts -O dtb -Wno-unit_address_vs_reg -Wno-simple_bus_reg \
    -o "$DIST/dtb/mt6789.dtb" "$DTS_DIR/mt6789-x6837_h897.dts" 2>&1 | tee "$DIST/logs/08a_dtb.log"; then
  record_status "dtb-mt6789" "PASS" "$(stat -c%s "$DIST/dtb/mt6789.dtb") bytes"
else
  record_status "dtb-mt6789" "FAIL" "see logs/08a_dtb.log"
fi

if dtc -@ -I dts -O dtb -Wno-unit_address_vs_reg -Wno-simple_bus_reg \
    -o "$WORK/mt6789-x6837_h897-overlay.dtbo" "$DTS_DIR/mt6789-x6837_h897-overlay.dts" 2>&1 | tee "$DIST/logs/08b_dtbo.log"; then
  record_status "dtbo-overlay" "PASS" "$(stat -c%s "$WORK/mt6789-x6837_h897-overlay.dtbo") bytes"
else
  record_status "dtbo-overlay" "FAIL" "see logs/08b_dtbo.log"
fi

python3 scripts/package_modules.py \
  --krel "$KREL" \
  --stage-ko "$STAGE_KO" \
  --dist "$DIST" \
  --kernel-image-gz "$DIST/Image.gz" \
  --dtbo-blob "$WORK/mt6789-x6837_h897-overlay.dtbo" \
  --status-file "$STATUS_FILE" \
  $( [ "$STRIP_MODULES" = "true" ] && echo "--strip" )

echo "=== Done! Check $DIST/BUILD_REPORT.md ==="
