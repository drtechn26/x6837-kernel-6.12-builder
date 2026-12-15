#!/usr/bin/env python3
"""Package built 6.12 kernel modules into ramdisk/ & vendor_dlkm/ with depmod-ordered modules.load,
pack AOSP DTBO v0 image (page_size=2048), and write BUILD_REPORT.md."""

import argparse
import gzip
import os
import re
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path

# Boot-critical modules needed during first-stage init / display / storage / power / USB
RAMDISK_SEED_PREFIXES = (
    "clk-",
    "pinctrl-",
    "mtk-scpsys",
    "mtk-pmic-wrap",
    "mtk_wdt",
    "spi-mt65xx",
    "i2c-mt65xx",
    "mt6397",
    "mt6358-",
    "mt635x-",
    "mt6375",
    "mt6577_auxadc",
    "mtk-pmic-keys",
    "mtk-kpd",
    "rtc-mt6397",
    "mtk-devinfo",
    "mtk-sd",
    "phy-mtk-",
    "ufs-mediatek",
    "musb_",
    "extcon-mtk-usb",
    "tcpc_",
    "tcpci_",
    "rt_pd_manager",
    "pd_dbg_info",
    "charger_class",
    "adapter_class",
    "mtk_charger_",
    "mtk_battery_",
    "mtk_chg_type_det",
    "mtk_pd_",
    "mtk_rfc_adapter",
    "mtk_pep",
    "hl7138",
    "sc8950",
    "rt5133-",
    "pwm-mtk-disp",
    "leds-mtk",
    "mtk_disp_notify",
    "mtk-dbg-stubs",
    "mtk-dvfsrc",
    "system_heap",
    "mtk-smi",
    "mtk_iommu",
    "mtk-cmdq-",
    "cmdq-platform-",
    "mtk_sync",
    "mtk_panel_ext",
    "mediatek-drm",
    "tran_common_class",
    "tran_drm_panel_i2c",
    "ili7807s_",
    "il77600a_",
    "ft8725_",
    "mtk-dramc",
    "emi",
    "mtk-emi",
    "mtk-mmdvfs",
    "mmqos-",
    "mtk-icc-",
    "extdev_io_class",
    "mcDrvModule",
    "clkbuf",
    "fhctl",
    "cfg80211",
)

RECOVERY_EXTRA_PREFIXES = (
    "tran_touch",
    "ilitek_",
    "focaltech_",
    "mtk-cqdma",
    "mtk-mbox",
    "mtk_rpmsg_mbox",
    "mtk_tinysys_ipi",
    "tinysys-scmi",
    "sspm_v3",
    "mcupm",
    "scp",
    "mtk_qos",
    "thermal_",
    "soc_temp_",
    "board_temp",
    "pmic_temp",
    "zram",
    "zsmalloc",
    "lzo",
)


def pack_dtbo_v0(dtbo_blob: Path, out_img: Path, page_size: int = 2048) -> None:
    """Create standard AOSP DTBO v0 image matching stock X6837 dtbo.img header."""
    data = dtbo_blob.read_bytes()
    header_size = 32  # dt_table_header
    entry_size = 32   # dt_table_entry
    entries_offset = header_size
    dt_offset = header_size + entry_size
    total_size = dt_offset + len(data)

    # struct dt_table_header (big-endian 8 x uint32)
    # magic, total_size, header_size, dt_entry_size, dt_entry_count, dt_entries_offset, page_size, version
    hdr = struct.pack(
        ">8I",
        0xD7B7AB1E,
        total_size,
        header_size,
        entry_size,
        1,
        entries_offset,
        page_size,
        0,
    )
    # struct dt_table_entry (big-endian 8 x uint32): dt_size, dt_offset, id, rev, custom[4]
    entry = struct.pack(">8I", len(data), dt_offset, 0, 0, 0, 0, 0, 0)
    out_img.write_bytes(hdr + entry + data)


def extract_linux_version(image_gz: Path) -> str:
    try:
        raw = gzip.decompress(image_gz.read_bytes())
        m = re.search(rb"Linux version [^\x00\n]{10,200}", raw)
        if m:
            return m.group(0).decode("utf-8", "ignore")
    except Exception:
        pass
    return "unknown"


def get_vermagic(ko_path: Path) -> str:
    try:
        out = subprocess.check_output(["modinfo", "-F", "vermagic", str(ko_path)], stderr=subprocess.DEVNULL).decode().strip()
        return out or "unknown"
    except Exception:
        return "unknown"


def run_depmod_graph(ko_map: dict[str, Path], krel: str) -> dict[str, list[str]]:
    """Build dependency graph {mod.ko: [dep1.ko, ...]} using modinfo -F depends."""
    # Map normalized module name (hyphens/underscores interchangeable in kmod) -> filename.ko
    norm_to_file = {name[:-3].replace("-", "_"): name for name in ko_map}
    deps: dict[str, list[str]] = {name: [] for name in ko_map}
    for name, src in ko_map.items():
        try:
            raw = subprocess.check_output(
                ["modinfo", "-F", "depends", str(src)], stderr=subprocess.DEVNULL
            ).decode().strip()
        except Exception:
            raw = ""
        if raw:
            resolved = []
            for d in raw.split(","):
                d_norm = d.strip().replace("-", "_")
                if d_norm in norm_to_file and norm_to_file[d_norm] != name:
                    resolved.append(norm_to_file[d_norm])
            deps[name] = resolved
    return deps


def topo_order(selected: set[str], deps: dict[str, list[str]]) -> list[str]:
    visited: set[str] = set()
    order: list[str] = []

    def dfs(node: str) -> None:
        if node in visited or node not in selected:
            return
        visited.add(node)
        for d in deps.get(node, []):
            dfs(d)
        order.append(node)

    for m in sorted(selected):
        dfs(m)
    return order


def close_deps(seeds: set[str], deps: dict[str, list[str]]) -> set[str]:
    result = set(seeds)
    stack = list(seeds)
    while stack:
        cur = stack.pop()
        for d in deps.get(cur, []):
            if d not in result:
                result.add(d)
                stack.append(d)
    return result


def matches_prefix(name: str, prefixes: tuple[str, ...]) -> bool:
    return any(name.startswith(p) for p in prefixes)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--krel", required=True)
    ap.add_argument("--stage-ko", required=True)
    ap.add_argument("--dist", required=True)
    ap.add_argument("--kernel-image-gz", required=True)
    ap.add_argument("--dtbo-blob", required=True)
    ap.add_argument("--status-file", required=True)
    ap.add_argument("--strip", action="store_true")
    args = ap.parse_args()

    stage_ko = Path(args.stage_ko)
    dist = Path(args.dist)
    ramdisk_dir = dist / "ramdisk"
    vdlkm_dir = dist / "vendor_dlkm"
    ramdisk_dir.mkdir(parents=True, exist_ok=True)
    vdlkm_dir.mkdir(parents=True, exist_ok=True)

    # Pack dtbo.img if compiled overlay exists
    dtbo_blob = Path(args.dtbo_blob)
    dtbo_img = dist / "dtbo.img"
    dtbo_note = "NOT BUILT"
    if dtbo_blob.exists() and dtbo_blob.stat().st_size > 0:
        pack_dtbo_v0(dtbo_blob, dtbo_img, page_size=2048)
        dtbo_note = f"{dtbo_img.stat().st_size} bytes (v0, page_size=2048)"

    # Collect all .ko modules (prefer out-of-tree modules over core if name collides)
    ko_map: dict[str, Path] = {}
    ko_source: dict[str, str] = {}
    for bucket in sorted(stage_ko.iterdir()):
        if not bucket.is_dir():
            continue
        if bucket.name == "core":
            continue  # add core first below
    buckets = [stage_ko / "core"] + [b for b in sorted(stage_ko.iterdir()) if b.is_dir() and b.name != "core"]
    for bucket in buckets:
        if not bucket.exists():
            continue
        for ko in sorted(bucket.glob("*.ko")):
            ko_map[ko.name] = ko
            ko_source[ko.name] = bucket.name

    # Strip debug symbols if requested
    if args.strip and ko_map:
        strip_bin = shutil.which("llvm-strip") or shutil.which("strip")
        if strip_bin:
            for ko in ko_map.values():
                subprocess.run([strip_bin, "--strip-debug", str(ko)], check=False)

    deps = run_depmod_graph(ko_map, args.krel)

    # Partition into ramdisk, recovery, and vendor_dlkm
    ramdisk_seeds = {m for m in ko_map if matches_prefix(m, RAMDISK_SEED_PREFIXES)}
    ramdisk_set = close_deps(ramdisk_seeds, deps)

    recovery_seeds = ramdisk_set | {m for m in ko_map if matches_prefix(m, RECOVERY_EXTRA_PREFIXES)}
    recovery_set = close_deps(recovery_seeds, deps)

    vdlkm_set = set(ko_map.keys()) - ramdisk_set

    ramdisk_order = topo_order(ramdisk_set, deps)
    recovery_order = topo_order(recovery_set, deps)
    vdlkm_order = topo_order(vdlkm_set, deps)

    # Copy .ko files (ramdisk folder needs both ramdisk + recovery modules, matching X6837 BoardConfig.mk)
    for m in sorted(ramdisk_set | recovery_set):
        shutil.copy2(ko_map[m], ramdisk_dir / m)
    for m in vdlkm_order:
        shutil.copy2(ko_map[m], vdlkm_dir / m)

    (ramdisk_dir / "modules.load").write_text("\n".join(ramdisk_order) + ("\n" if ramdisk_order else ""))
    (ramdisk_dir / "modules.load.recovery").write_text("\n".join(recovery_order) + ("\n" if recovery_order else ""))
    (vdlkm_dir / "modules.load").write_text("\n".join(vdlkm_order) + ("\n" if vdlkm_order else ""))

    # Inspect vermagic & kernel version
    linux_ver = extract_linux_version(Path(args.kernel_image_gz))
    sample_vermagic = "none"
    mali_mod_ver = "unknown"
    if "mali_kbase_mt6789.ko" in ko_map:
        try:
            mali_mod_ver = subprocess.check_output(
                ["modinfo", "-F", "version", str(ko_map["mali_kbase_mt6789.ko"])],
                stderr=subprocess.DEVNULL,
            ).decode().strip() or "unknown"
        except Exception:
            pass
    for candidate in ("mali_kbase_mt6789.ko", "clk-mt6789.ko"):
        if candidate in ko_map:
            sample_vermagic = get_vermagic(ko_map[candidate])
            break
    if sample_vermagic == "none" and ko_map:
        sample_vermagic = get_vermagic(next(iter(ko_map.values())))

    # Build Markdown summary
    status_rows = []
    if Path(args.status_file).exists():
        for line in Path(args.status_file).read_text().splitlines():
            parts = line.split("\t")
            if len(parts) == 3:
                status_rows.append(parts)

    lines = [
        "# X6837 Kernel 6.12 Build Report",
        "",
        f"- **Kernel Release**: `{args.krel}`",
        f"- **Linux Version**: `{linux_ver}`",
        f"- **Module Vermagic**: `{sample_vermagic}`",
        f"- **Mali Kbase Version (`modinfo`)**: `{mali_mod_ver}`",
        f"- **DTB (`dtb/mt6789.dtb`)**: `{(dist / 'dtb' / 'mt6789.dtb').stat().st_size if (dist / 'dtb' / 'mt6789.dtb').exists() else 0} bytes`",
        f"- **DTBO (`dtbo.img`)**: `{dtbo_note}`",
        f"- **Total `.ko` Modules**: `{len(ko_map)}` (ramdisk: `{len(ramdisk_order)}`, recovery: `{len(recovery_order)}`, vendor_dlkm: `{len(vdlkm_order)}`)",
        "",
        "## Component Build Status",
        "",
        "| Component | Status | Details |",
        "|---|---|---|",
    ]
    for comp, st, detail in status_rows:
        lines.append(f"| `{comp}` | **{st}** | {detail} |")

    lines += [
        "",
        "## Key Out-of-Tree Modules Check",
        "",
    ]
    key_mods = [
        "mali_kbase_mt6789.ko",
        "mtk_gpufreq_mt6789.ko",
        "ged.ko",
        "mediatek-drm.ko",
        "ili7807s_fhdp_dsi_vdo_tm_tm_120hz_x6837.ko",
        "tran_touch.ko",
        "tran-fp.ko",
        "imgsensor_isp6s.ko",
        "mainaf.ko",
        "mtk_rfc_adapter.ko",
        "hl7138.ko",
        "sc8950.ko",
        "ccci_md_all.ko",
        "snd-soc-mt6789-afe.ko",
        "wmt_drv.ko",
        "gps_drv_stp.ko",
        "wmt_chrdev_wifi.ko",
        "wlan_drv_gen4m_6789.ko",
        "bt_drv_6789.ko",
        "cfg80211.ko",
        "fmradio_drv_mt6631_6635.ko",
    ]
    for km in key_mods:
        present = km in ko_map
        where = "ramdisk" if km in ramdisk_set else ("vendor_dlkm" if km in vdlkm_set else "MISSING")
        lines.append(f"- `{'OK' if present else 'MISSING'}` `{km}` ({where})")

    (dist / "BUILD_REPORT.md").write_text("\n".join(lines) + "\n")


if __name__ == "__main__":
    main()
