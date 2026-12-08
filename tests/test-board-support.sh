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
# 必须兼容 ImmortalWrt 官方固件 board name，否则 LuCI 升级报 Device not supported
grep -q 'mangopi,m87k' "$device_mk" || { echo "device mk 缺少 mangopi,m87k 兼容名"; exit 1; }

# [启动关键] spi1 必须 disabled：eMMC 的 emmc_45 组复用 SPI1_CLK(pin21)，
# 若 spi1 设成 okay 会抢占该引脚，导致 mmc0 初始化失败、rootfs 挂载卡死。
# 校验 &spi1 块内 status 为 disabled（块外其它 status 不算）。
spi1_block=$(sed -n '/^&spi1 {/,/^};/p' "$dts")
[ -n "$spi1_block" ] || { echo "DTS 缺少 &spi1 块"; exit 1; }
echo "$spi1_block" | grep -q 'status = "disabled"' || { echo "DTS &spi1 未 disabled（与 eMMC 引脚冲突）"; exit 1; }
if echo "$spi1_block" | grep -q 'status = "okay"'; then echo "DTS &spi1 仍为 okay（与 eMMC 引脚冲突）"; exit 1; fi
# mmc0 应保持 okay 且 8bit
mmc_block=$(sed -n '/^&mmc0 {/,/^};/p' "$dts")
echo "$mmc_block" | grep -q 'status = "okay"' || { echo "DTS &mmc0 未启用"; exit 1; }
echo "$mmc_block" | grep -q 'bus-width = <8>' || { echo "DTS &mmc0 非 8bit"; exit 1; }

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
