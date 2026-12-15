# Infinix HOT 40 Pro (X6837) — Linux 6.12 GKI Kernel Builder

GitHub Actions builder for **Infinix HOT 40 Pro (X6837 / MT6789)** Linux **6.12 GKI** kernel and out-of-tree modules targeting **LineageOS 23.2 (Android 16 QPR2)**.

## Upstream Sources
- **GKI 6.12 Core Kernel**: `vlxlxlv/android-kernel-common-6.12` (`android16-6.12`)
- **MT6789 / X6837 Device Modules**: `mt6789-transsion/android_kernel_devices_modules-6.12` (`lineage-23.2`)
- **MediaTek Vendor Modules (Mali r54p1 + Connectivity)**: `mt6789-transsion/android_vendor_mediatek_kernel_modules-6.12` (`lineage-23.2`)

## Outputs (Artifact: `x6837-kernel-6.12`)
- `Image.gz` (and uncompressed `Image`)
- `dtb/mt6789.dtb`
- `dtbo.img` (DTBO v0, `page_size=2048`)
- `ramdisk/*.ko`, `ramdisk/modules.load`, `ramdisk/modules.load.recovery`
- `vendor_dlkm/*.ko`, `vendor_dlkm/modules.load`
- `kernel-headers.tar.xz`
- `BUILD_REPORT.md` & per-component logs
