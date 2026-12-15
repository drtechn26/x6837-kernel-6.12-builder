# Infinix HOT 40 Pro (`X6837`) — Linux 6.12 GKI Kernel Builder

Automated **GitHub Actions** builder untuk mengcompile **Linux 6.12 GKI Kernel**, seluruh **out-of-tree modules** (device modules, Mali `r54p1`, connectivity WMT/Wi-Fi/BT/GPS), **DTB/DTBO**, serta **LineageOS `kernel-headers`** untuk **Infinix HOT 40 Pro (`X6837` / `mt6789`)** pada **LineageOS 23.2 (Android 16 QPR2)**.

Hasil build siap pakai otomatis di-push ke branch **[`prebuilt-lineage-23.2`](https://github.com/drtechn26/x6837-kernel-6.12-builder/tree/prebuilt-lineage-23.2)** sehingga bisa langsung di-sync oleh `repo` sebagai `device/infinix/X6837-kernel` (lihat juga [`drtechn26/android_device_infinix_X6837`](https://github.com/drtechn26/android_device_infinix_X6837)).

---

## Upstream Sources

| Komponen | Repository | Branch |
|---|---|---|
| Core GKI 6.12 Kernel | `vlxlxlv/android-kernel-common-6.12` | `android16-6.12` |
| X6837 / MT6789 Device Modules & DTS | `mt6789-transsion/android_kernel_devices_modules-6.12` | `lineage-23.2` |
| MediaTek Vendor Modules (Mali `r54p1` + Connectivity) | `mt6789-transsion/android_vendor_mediatek_kernel_modules-6.12` | `lineage-23.2` |

---

## Perbaikan Build yang Diterapkan Otomatis di `scripts/build.sh`

1. **Toolchain & BTF**: Menggunakan AOSP Clang `r536225` + compile **`pahole v1.29`** (mengatasi error `Reached the limit of per-CPU variables: 4096` pada `pahole 1.25` bawaan Ubuntu 24.04) dengan cache Clang/`pahole`/`ccache`.
2. **Non-Rust C `ashmem`**: Menonaktifkan `CONFIG_RUST` dan mempertahankan `CONFIG_ASHMEM=y` (memakai implementasi C ashmem dari `vlxlxlv`).
3. **Wireless Subsystem (`cfg80211` / `mac80211`)**: Mengaktifkan `CONFIG_CFG80211=m`, `CONFIG_NL80211_TESTMODE=y`, dan `CONFIG_MAC80211=m` (sesuai `mgk_64_k612_defconfig`) agar `wlan_drv_gen4m_6789.ko` lolos `modpost` tanpa unresolved symbols.
4. **Out-of-Tree MTK Fixes (Linux 6.12 + Clang 19)**:
   - Menambahkan `KCFLAGS="-Wno-error"` untuk modul out-of-tree (`mtk_iommu.c` `-Wundef`).
   - Memperbaiki return type `static inline void mtk_dvfsrc_thernal_notify` di `dvfsrc-exp.h`.
   - Menyesuaikan `class_create()` (argumen tunggal Linux 6.4+) di `wmt_cdev_wifi.c` dan `fm_module.c`, serta `mt_fm_remove` return `void` (Linux 6.11+).
   - Menambahkan include path `$DM/drivers/misc/mediatek/include{,/mt-plat}` dan `KBUILD_EXTRA_SYMBOLS` berantai (`device_modules` → `wmt_drv` → `wmt_chrdev_wifi` → `wlan_drv_gen4m_6789` / `bt_drv_6789` / `gps_drv_stp`).
5. **Packaging Otomatis (`scripts/package_modules.py`)**:
   - Pack `dtbo.img` format AOSP DTBO v0 (`page_size=2048`, `60481 bytes` persis seperti stock).
   - Strip simbol debug `.ko`, urutkan dependency secara topologis via `modinfo -F depends`, dan pisahkan ke `ramdisk/` (`modules.load` + `modules.load.recovery`) dan `vendor_dlkm/` (`modules.load`).
   - Generate `kernel-headers/Makefile` + `kernel-headers/usr/include` sesuai format `TARGET_KERNEL_SOURCE` LineageOS.

---

## Status Build Terverifikasi (`prebuilt-lineage-23.2`)

- **Kernel**: `6.12.119-v1llhaze!-renako-g859e5832345c`
- **Total Modul**: **297 `.ko`** (`ramdisk`: 117, `recovery`: 134, `vendor_dlkm`: 180)
- **Komponen Inti (10/10 PASS)**:
  - `core-kernel-6.12` (111 core `.ko` + `cfg80211.ko`)
  - `device_modules-6.12` (178 modul: display X6837, touch, 33W charging, audio, modem, sensorhub, `tran-fp`, `imgsensor_isp6s`, `mainaf`, `mtk_gpufreq_mt6789`, `ged`, dll.)
  - `gpu_mali_r54p1` (`mali_kbase_mt6789.ko`, `r54p1-12eac0`, UK `11.46`)
  - `conn_wmt_drv` (`wmt_drv.ko`)
  - `conn_gps_stp` (`gps_drv_stp.ko`)
  - `conn_wlan_adaptor` (`wmt_chrdev_wifi.ko`)
  - `conn_wlan_gen4m_6789` (`wlan_drv_gen4m_6789.ko`)
  - `conn_bt_wmt` (`bt_drv_6789.ko`)
  - `dtb-mt6789` (`dtb/mt6789.dtb`, 204,082 bytes)
  - `dtbo-overlay` (`dtbo.img`, 60,481 bytes)

---

## Cara Menjalankan Rebuild

Via GitHub CLI:
```bash
gh workflow run build-kernel-6.12.yml -R drtechn26/x6837-kernel-6.12-builder
```
Atau lewat tab **Actions → Build X6837 Kernel 6.12 → Run workflow**.
Setelah selesai, branch `prebuilt-lineage-23.2` otomatis terbarui dan artifact `.zip` tersedia di halaman run.

Untuk panduan lengkap build ROM LineageOS 23.2, lihat **[`drtechn26/android_device_infinix_X6837/BUILD_GUIDE.md`](https://github.com/drtechn26/android_device_infinix_X6837/blob/lineage-23.2/BUILD_GUIDE.md)**.
