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

# [LED] m87k-leds 服务：每次启动强制把 4 个 PHY LED 绑定到物理网口，
# 避免 uci-defaults 一次性执行 / sysupgrade 保留配置导致 WAN 黄灯停留 heartbeat。
led_svc="$PROJECT_DIR/files/etc/init.d/m87k-leds"
[ -f "$led_svc" ] || { echo "缺失: $led_svc（WAN 黄灯修复服务）"; exit 1; }
[ -x "$led_svc" ] || { echo "m87k-leds 不可执行"; exit 1; }
sh -n "$led_svc" || { echo "m87k-leds 语法错误"; exit 1; }
grep -q 'START=96' "$led_svc" || { echo "m87k-leds START 顺序不对"; exit 1; }
grep -q 'mdio-bus:0f:amber:wan' "$led_svc" || { echo "m87k-leds 缺少 WAN 黄灯绑定"; exit 1; }
grep -q 'echo netdev' "$led_svc" || { echo "m87k-leds 未设置 netdev 触发器"; exit 1; }
# 内核 6.18 netdev 触发器没有文本 mode 属性，必须逐位写 link/tx/rx；
# 若退回 echo "$mode" > .../mode 会导致所有模式位为 0、4 个灯全灭。
grep -q 'link_2500' "$led_svc" || { echo "m87k-leds 未逐位处理 netdev link_* 属性"; exit 1; }
grep -q 'echo 1 > "$base/$m"' "$led_svc" || { echo "m87k-leds 未逐位置 1（mode 文本属性在 6.18 不存在）"; exit 1; }
if grep -q 'echo "$mode" > "$base/mode"' "$led_svc"; then
  echo "m87k-leds 仍在使用已废弃的 netdev mode 文本属性"; exit 1
fi
grep -q '_bind_all' "$led_svc" || { echo "m87k-leds 未对 4 个灯独立重试"; exit 1; }
grep -q '/sys/class/net/eth1/carrier' "$led_svc" || {
  echo "m87k-leds 缺少等待 WAN carrier up 后重绑"; exit 1;
}
# carrier 等待必须盯住 WAN(eth1) 自身：若 eth0/eth1 任一 up 就 break，
# LAN 先 up 会让 WAN 仍在 down 时提前重绑。不得出现 eth0 carrier 的 break。
if grep -q 'cat /sys/class/net/eth0/carrier.*&& break' "$led_svc"; then
  echo "m87k-leds carrier 等待被 eth0(LAN) 提前 break，WAN 黄灯会漏重绑"; exit 1
fi
grep -q 'seq 1 60' "$led_svc" || {
  echo "m87k-leds WAN carrier 等待窗口不足（应为 60 秒）"; exit 1;
}

# [DTS] WAN 黄灯 LED1 必须接在 2p5gbe_led1_0 引脚组：
# 此前误用 led1_1_pins 导致绿灯亮、黄灯不亮（实板确认）。
grep -q '<&i2p5gbe_led0_pins>, <&i2p5gbe_led1_0_pins>' "$dts" || {
  echo "DTS WAN PHY LED1 引脚组应为 i2p5gbe_led1_0_pins（黄灯）"; exit 1;
}
# 只校验实际生效的 pinctrl-0 赋值行，注释里为说明历史而保留的旧名不算。
if grep 'pinctrl-0 =' "$dts" | grep -q 'i2p5gbe_led1_1_pins'; then
  echo "DTS pinctrl-0 仍误用 i2p5gbe_led1_1_pins（黄灯接错引脚会不亮）"; exit 1
fi

uc_leds="$PROJECT_DIR/files/etc/uci-defaults/98-m87k-leds"
grep -q 'm87k-leds enable' "$uc_leds" || { echo "uci-defaults 未启用 m87k-leds 服务"; exit 1; }
rc_link="$PROJECT_DIR/files/etc/rc.d/S96m87k-leds"
[ -L "$rc_link" ] || { echo "缺少 m87k-leds 开机自启链接"; exit 1; }
[ "$(readlink "$rc_link")" = "../init.d/m87k-leds" ] || { echo "m87k-leds 自启链接指向错误"; exit 1; }

# 预编译引导二进制大小 sanity（BL2 ~4MB，FIP 4MB）
bl2_size=$(stat -c%s "$prebuilt_bl2"); fip_size=$(stat -c%s "$prebuilt_fip")
[ "$bl2_size" -gt 3000000 ] || { echo "BL2 大小异常: $bl2_size"; exit 1; }
[ "$fip_size" -eq 4194304 ] || { echo "FIP 大小异常: $fip_size"; exit 1; }

echo "OK: 板级支持自检通过"
