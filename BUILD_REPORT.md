# X6837 Kernel 6.12 Build Report

- **Kernel Release**: `6.12.119-v1llhaze!-renako-g859e5832345c`
- **Linux Version**: `Linux version 6.12.119-v1llhaze!-renako-g859e5832345c (runner@ip-10-0-129-22) (Android (12833971, +pgo, +bolt, +lto, +mlgo, based on r536225) clang version 19.0.1 (https://android.googlesource.com/toolchain/llvm-pr`
- **Module Vermagic**: `6.12.119-v1llhaze!-renako-g859e5832345c SMP preempt mod_unload modversions aarch64`
- **Mali Kbase Version (`modinfo`)**: `r54p1-12eac0 (UK version 11.46)`
- **DTB (`dtb/mt6789.dtb`)**: `204082 bytes`
- **DTBO (`dtbo.img`)**: `60481 bytes (v0, page_size=2048)`
- **Total `.ko` Modules**: `297` (ramdisk: `117`, recovery: `134`, vendor_dlkm: `180`)

## Component Build Status

| Component | Status | Details |
|---|---|---|
| `core-kernel-6.12` | **PASS** | 6.12.119-v1llhaze!-renako-g859e5832345c |
| `device_modules-6.12` | **PASS** | 178 modules |
| `gpu_mali_r54p1` | **PASS** | 1 modules |
| `conn_wmt_drv` | **PASS** | 1 modules |
| `conn_gps_stp` | **PASS** | 1 modules |
| `conn_wlan_adaptor` | **PASS** | 1 modules |
| `conn_wlan_gen4m_6789` | **PASS** | 1 modules |
| `conn_bt_wmt` | **PASS** | 1 modules |
| `conn_fmradio` | **FAIL** | rc=2 (see logs/07b_conn_fmradio.log) |
| `dtb-mt6789` | **PASS** | 204082 bytes |
| `dtbo-overlay` | **PASS** | 60417 bytes |

## Key Out-of-Tree Modules Check

- `OK` `mali_kbase_mt6789.ko` (vendor_dlkm)
- `OK` `mtk_gpufreq_mt6789.ko` (vendor_dlkm)
- `OK` `ged.ko` (vendor_dlkm)
- `OK` `mediatek-drm.ko` (ramdisk)
- `OK` `ili7807s_fhdp_dsi_vdo_tm_tm_120hz_x6837.ko` (ramdisk)
- `OK` `tran_touch.ko` (ramdisk)
- `OK` `tran-fp.ko` (vendor_dlkm)
- `OK` `imgsensor_isp6s.ko` (vendor_dlkm)
- `OK` `mainaf.ko` (vendor_dlkm)
- `OK` `mtk_rfc_adapter.ko` (ramdisk)
- `OK` `hl7138.ko` (ramdisk)
- `OK` `sc8950.ko` (ramdisk)
- `OK` `ccci_md_all.ko` (vendor_dlkm)
- `OK` `snd-soc-mt6789-afe.ko` (vendor_dlkm)
- `OK` `wmt_drv.ko` (vendor_dlkm)
- `OK` `gps_drv_stp.ko` (vendor_dlkm)
- `OK` `wmt_chrdev_wifi.ko` (vendor_dlkm)
- `OK` `wlan_drv_gen4m_6789.ko` (vendor_dlkm)
- `OK` `bt_drv_6789.ko` (vendor_dlkm)
- `OK` `cfg80211.ko` (ramdisk)
- `MISSING` `fmradio_drv_mt6631_6635.ko` (MISSING)

## Mali GPU Kernel vs Userspace Verification

- Kernel Mali driver (`mali_kbase_mt6789.ko`): `r54p1-12eac0` (JM Valhall/Avalon)
- `vlxlxlv/android_vendor_infinix_X6837@lineage-24.0` `libGLES_mali.so`: `r38p1-01eac0 `
- `mmetem55/android_vendor_infinix_X6837@lineage-23.2` `libGLES_mali.so`: `r32p1-00bet0 r32p1-01eac0 `
