#!/usr/bin/env bash
# 板级支持自检：不依赖 OpenWrt 源码，几秒内完成。
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

dts="$PROJECT_DIR/board/m87k/kernel/base/dts/mt7987a-widora-mangopi-m87k.dts"
device_mk="$PROJECT_DIR/board/m87k/mediatek-filogic-device.mk"
prebuilt_bl2="$PROJECT_DIR/board/m87k/prebuilt/mt7987-sdmmc-comb-bl2.img"
prebuilt_fip="$PROJECT_DIR/board/m87k/prebuilt/mt7987_m87k-u-boot.fip"

for f in "$dts" "$device_mk" "$prebuilt_bl2" "$prebuilt_fip"; do
  [ -f "$f" ] || { echo "缺失: $f"; exit 1; }
done

grep -q 'compatible = "widora,mangopi-m87k"' "$dts" || { echo "DTS 缺少 board compatible"; exit 1; }
grep -q 'define Device/widora_mangopi-m87k' "$device_mk" || { echo "device mk 缺少设备定义"; exit 1; }
grep -q 'squashfs-sdcard.img.gz' "$device_mk" || { echo "device mk 缺少 SD 卡镜像"; exit 1; }
grep -q 'm87k-gpt' "$device_mk" || { echo "device mk 缺少自定义 GPT"; exit 1; }

# LuCI 后台上传升级（sysupgrade-tar）：镜像配方 + 设备端 platform.sh 必须齐全
grep -q 'IMAGES := kernel.itb sysupgrade.bin' "$device_mk" || { echo "device mk 缺少 sysupgrade.bin 镜像"; exit 1; }
grep -q 'sysupgrade-tar kernel=' "$device_mk" || { echo "device mk 未用 FIT 内核打包 sysupgrade"; exit 1; }
grep -q 'append-metadata' "$device_mk" || { echo "device mk 的 sysupgrade 缺少 metadata"; exit 1; }
grep -q 'SUPPORTED_DEVICES += widora,mangopi-m87k' "$device_mk" || { echo "device mk 缺少 supported_devices 声明"; exit 1; }
platform_sh="$PROJECT_DIR/files/lib/upgrade/platform.sh"
[ -f "$platform_sh" ] || { echo "缺失: $platform_sh"; exit 1; }
sh -n "$platform_sh" || { echo "platform.sh 语法错误"; exit 1; }
[ "$(grep -c 'widora,mangopi-m87k' "$platform_sh")" -ge 3 ] || {
  echo "platform.sh 缺少 M87K 的 emmc/校验/配置保留分支"; exit 1;
}
grep -q 'emmc_do_upgrade' "$platform_sh" || { echo "platform.sh 缺少 emmc_do_upgrade"; exit 1; }

# 预编译引导二进制大小 sanity（BL2 ~4MB，FIP 4MB）
bl2_size=$(stat -c%s "$prebuilt_bl2"); fip_size=$(stat -c%s "$prebuilt_fip")
[ "$bl2_size" -gt 3000000 ] || { echo "BL2 大小异常: $bl2_size"; exit 1; }
[ "$fip_size" -eq 4194304 ] || { echo "FIP 大小异常: $fip_size"; exit 1; }

echo "OK: 板级支持自检通过"
