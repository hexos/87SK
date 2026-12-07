#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""
为 Widora MangoPi M87K 生成 U-Boot eMMC 烧录脚本。

输入是 OpenWrt 构建产出的「完整 eMMC 镜像」（squashfs-sdcard.img[.gz]）：
它从 LBA 0 开始包含 保护性 MBR + GPT + bl2/fip/kernel/rootfs 各分区。
本脚本直接解析镜像里的 GPT 分区表（自动探测扇区大小），因此生成的
mmc write 命令与实际镜像布局严格一致，不依赖 ptgen 的内部参数。

产出两个文件到 --output-dir：
  emmc-flash-cmds.txt    纯 U-Boot 命令序列，可复制到串口终端逐条执行
  EMMC-FLASH-GUIDE.md    中文烧录指南（分区表 / 三种载入方式 / 验证 / 恢复）

用法：
  scripts/gen-emmc-flash-script.py \
      --image artifacts/.../openwrt-...-squashfs-sdcard.img.gz \
      --output-dir artifacts/.../m87k
"""

import argparse
import datetime
import gzip
import os
import struct
import sys

GPT_MAGIC = b"EFI PART"
UBOOT_BLKSZ = 512          # U-Boot mmc write 恒以 512 字节为一块
VALID_SECTORS = (512, 1024, 2048, 4096)


def load_image(path):
    """读取镜像，自动处理 .gz。"""
    if path.endswith(".gz"):
        with gzip.open(path, "rb") as fh:
            return fh.read()
    with open(path, "rb") as fh:
        return fh.read()


def try_parse_gpt(data, sector_size, hdr_off):
    """用给定扇区大小尝试解析 GPT；失败返回 None。"""
    if hdr_off + 92 > len(data):
        return None
    # GPT header 字段（UEFI 2.x，小端）：
    #   0x48 partition entry start LBA (u64)
    #   0x50 number of partition entries (u32)
    #   0x54 size of one partition entry (u32)
    part_start_lba = struct.unpack_from("<Q", data, hdr_off + 0x48)[0]
    num_entries = struct.unpack_from("<I", data, hdr_off + 0x50)[0]
    entry_size = struct.unpack_from("<I", data, hdr_off + 0x54)[0]
    if not (1 <= num_entries <= 4096) or not (128 <= entry_size <= 4096):
        return None
    entries_off = part_start_lba * sector_size
    if entries_off < 0 or entries_off + num_entries * entry_size > len(data):
        return None

    parts = []
    for i in range(num_entries):
        off = entries_off + i * entry_size
        # 全 0 的 type GUID 表示未使用的分区项
        if data[off:off + 16] == b"\x00" * 16:
            continue
        # Partition entry (128B)：0x00 type GUID, 0x10 unique GUID,
        #                          0x20 starting LBA, 0x28 ending LBA, 0x38 name
        start = struct.unpack_from("<Q", data, off + 0x20)[0]
        end = struct.unpack_from("<Q", data, off + 0x28)[0]
        name = data[off + 0x38:off + 0x38 + 72].decode("utf-16-le", "replace")
        name = name.rstrip("\x00").strip()
        if end < start:
            continue
        parts.append({
            "name": name or f"part{i}",
            "start_lba": start,
            "end_lba": end,
            "byte_offset": start * sector_size,
            "size_bytes": (end - start + 1) * sector_size,
        })
    return parts if parts else None


def parse_gpt(data):
    """返回 (sector_size, partitions)。"""
    hdr_off = data.find(GPT_MAGIC)
    if hdr_off < 0:
        raise ValueError("镜像中未找到 GPT（EFI PART）——请确认输入是含 GPT 的完整 eMMC 镜像")

    candidates = []
    for size in dict.fromkeys((*VALID_SECTORS, hdr_off)):
        if size <= 0 or size > 65536:
            continue
        parts = try_parse_gpt(data, size, hdr_off)
        if parts:
            candidates.append((size, parts))

    if not candidates:
        raise ValueError(f"在偏移 {hdr_off} 找到 GPT magic，但无法解析出任何分区")

    # GPT header 位于 LBA 1，故 hdr_off == 1 * sector_size；这是最可靠的推断。
    for size, parts in candidates:
        if size == hdr_off:
            return size, parts
    # 退而求其次：取解析出分区数最多的候选。
    return max(candidates, key=lambda item: len(item[1]))


def blk_off(byte_offset):
    if byte_offset % UBOOT_BLKSZ:
        raise ValueError(f"分区字节偏移 {byte_offset} 未按 512 字节对齐，无法用 mmc write 精确写入")
    return byte_offset // UBOOT_BLKSZ


def hexs(value):
    return f"0x{value:x}"


def build_commands(parts, total_blks, image_name):
    lines = []
    add = lines.append
    add("# ============================================================")
    add("# Widora MangoPi M87K - U-Boot eMMC 烧录命令（自动生成）")
    add(f"# 镜像: {image_name}")
    add(f"# 镜像总大小: {total_blks * UBOOT_BLKSZ} 字节 = {total_blks} 个 512B 块")
    add(f"# 生成时间: {datetime.datetime.now().astimezone().isoformat(timespec='seconds')}")
    add("# ============================================================")
    add("#")
    add("# 【重要】M87K 无 TF 卡槽，eMMC 板载。请先把镜像载入内存，")
    add("#        再执行 mmc write。载入方式见 EMMC-FLASH-GUIDE.md。")
    add("#        $loadaddr 须指向一块足够大的空闲 DRAM（镜像 ≤ 内存）。")
    add("#")
    add("# 说明：vendor U-Boot 实测支持 tftpboot / loady，但【不支持】ums/dfu/fatload。")
    add("#       因此镜像只能经 TFTP 或串口载入内存，再写 eMMC；没有 U 盘直刷/PC dd 的路子。")
    add("#")
    add("# ---------- 方案 A：整镜像刷写（推荐，连 GPT 一起写） ----------")
    add("# 一行流：设好 ipaddr/serverip 后，复制下面整行粘贴到串口（用 TFTP 载入）")
    add(f"setenv ipaddr 192.168.1.2; setenv serverip 192.168.1.100; setenv loadaddr 0x40000000; tftpboot $loadaddr {image_name}; mmc dev 0 0; mmc erase 0 {hexs(total_blks)}; mmc write $loadaddr 0 {hexs(total_blks)}; mmc part")
    add("# 或逐步执行（便于观察每一步输出）：")
    add("setenv loadaddr 0x40000000")
    add("mmc dev 0 0")
    add(f"mmc erase 0 {hexs(total_blks)}")
    add(f"mmc write $loadaddr 0 {hexs(total_blks)}")
    add("mmc part")
    add("# reset   # 重启进入新系统")
    add("#")
    add("# ---------- 方案 B：仅更新单个分区（镜像已在 $loadaddr）----------")
    add("# 用 setexpr 把 $loadaddr 加上分区在镜像内的字节偏移，得到源地址。")
    for p in parts:
        src_lba = blk_off(p["byte_offset"])
        cnt = p["size_bytes"] // UBOOT_BLKSZ
        add(f"# --- {p['name']} ---")
        add(f"setexpr paddr $loadaddr + {hexs(p['byte_offset'])}")
        add(f"mmc write $paddr {hexs(src_lba)} {hexs(cnt)}   # {p['name']}: {p['size_bytes'] // 1024} KiB")
    add("mmc part")
    return "\n".join(lines) + "\n"


def build_guide(parts, sector_size, total_blks, image_name, cmds_name):
    def h(n):
        return n // 1024 if n % 1024 == 0 else round(n / 1024, 1)

    lines = []
    add = lines.append
    add("# M87K eMMC 烧录指南（自动生成）")
    add("")
    add(f"> 由 `scripts/gen-emmc-flash-script.py` 解析镜像 GPT 生成。")
    add(f"> 镜像：`{image_name}` · 生成时间：{datetime.datetime.now().astimezone().isoformat(timespec='seconds')}")
    add("")
    add("## 0. 先看清这件事")
    add("")
    add("M87K **没有 TF 卡槽**，eMMC 是板载的。不能像 SD 卡那样用读卡器 `dd`。")
    add("**实测结论（反编译 vendor FIP 的命令表）**：vendor U-Boot 带 `tftpboot`、`loady`/`loadb`、")
    add("`mmc write`，但**不带** `ums` / `dfu` / `fastboot` / `fatload`。也就是说：")
    add("")
    add("- ❌ 不能把 eMMC 虚拟成 U 盘在 PC 上整盘 `dd`（无 `ums`/`dfu`）；")
    add("- ❌ 不能用 `fatload usb 0:1` 从 U 盘读镜像（无 `fatload`）；")
    add("- ✅ 可行路径只有：把镜像载入内存（TFTP 或串口），再用 `mmc write` 写 eMMC。")
    add("")
    add("刷写会**清空整块 eMMC**，先备份 factory 分区（校准数据），否则 Wi‑Fi MAC / 校准可能丢失。")
    add("")
    add("## 1. 镜像分区表（从 GPT 解析）")
    add("")
    add(f"GPT 扇区大小：**{sector_size} 字节**；U-Boot `mmc write` 块大小：**512 字节**。")
    add(f"镜像总大小：**{total_blks * UBOOT_BLKSZ} 字节（{h(total_blks * UBOOT_BLKSZ)} KiB）**，共 {total_blks} 个 512B 块。")
    add("")
    add("| 分区 | 字节偏移 | U-Boot LBA(512B) | 块数 | 大小 |")
    add("| --- | --- | --- | --- | --- |")
    for p in parts:
        add(f"| `{p['name']}` | {hexs(p['byte_offset'])} | {hexs(blk_off(p['byte_offset']))} | "
            f"{hexs(p['size_bytes'] // UBOOT_BLKSZ)} | {h(p['size_bytes'])} KiB |")
    add("")
    add("## 2. 把镜像载入内存（三选一）")
    add("")
    add("### 方式 A：TFTP（推荐，速度快）")
    add("")
    add("```")
    add("setenv ipaddr 192.168.1.2")
    add("setenv serverip 192.168.1.100")
    add(f"tftpboot $loadaddr {image_name}")
    add("```")
    add("")
    add("PC 上起一个 TFTP 服务，把镜像放到根目录。")
    add("")
    add("### 方式 B：串口 ymodem（无网络时，慢但可靠）")
    add("")
    add("vendor U-Boot 带 `loady`（ymodem）/ `loadb`（kermit）/ `loadx`（xmodem）。")
    add("用串口终端（如 minicom、secureCRT）的「发送文件 → ymodem」把镜像刷到内存：")
    add("")
    add("```")
    add("loady $loadaddr       # 终端随即弹出 ymodem 发送对话框，选镜像文件")
    add("```")
    add("")
    add("> 串口速率 115200，40MB 镜像走 ymodem 可能要十几分钟，仅作应急；能用 TFTP 就别用这个。")
    add("")
    add("## 3. 执行烧录")
    add("")
    add("最省事的方式：直接复制 `" + cmds_name + "` 「方案 A」的**一行流**整行粘贴到串口")
    add("（已包含设 IP、TFTP 载入、擦除、写入、校验）。想看每步输出则用同文件的逐步命令：")
    add("")
    add("```")
    add("mmc dev 0 0")
    add(f"mmc erase 0 {hexs(total_blks)}")
    add(f"mmc write $loadaddr 0 {hexs(total_blks)}")
    add("mmc part               # 应能看到上表的分区")
    add("reset")
    add("```")
    add("")
    add("若只想更新某个分区（如内核升级），用 `" + cmds_name + "` 的「方案 B」逐条执行。")
    add("")
    add("## 4. 验证")
    add("")
    add("```")
    add("mmc part                       # 检查 GPT 分区")
    add("mmc read $loadaddr 0x1800 1    # 读 LBA 0x1800 到内存，核对内容")
    add("printenv bootconf              # 若 U-Boot 支持，确认启动配置")
    add("```")
    add("")
    add("首次启动建议**接串口**（UART0，115200n8），观察 BL2→U-Boot→内核 DDR 初始化日志。")
    add("")
    add("## 5. 失败恢复")
    add("")
    add("- 写坏 BL2 导致完全无输出：用 TFTP 方式重新载入，只重写方案 A 的 `mmc write` 全量命令。")
    add("- 只写坏内核：单独执行方案 B 中 `kernel` 分区的命令。")
    add("- factory 分区（校准数据）务必提前备份：")
    add("```")
    add("mmc read $loadaddr <factory_LBA> <factory_blks>")
    add("tftpput $loadaddr <size> factory-backup.bin")
    add("```")
    add("")
    add("## 6. 说明")
    add("")
    add("- 本文命令中的地址/块数均由镜像 GPT 精确计算，**只适用于本镜像**；换镜像请重新运行生成器。")
    add("- 分区类型：GPT 中的 `fip` 为 `0xef`（EFI），`kernel` 为 `0x2e`，其余为 `0x83`。")
    add("- 引导链路实证见仓库 `docs/M87K-PORTING-NOTES.md` 第 4 节（FIP 内嵌 DTB 反编译）。")
    return "\n".join(lines) + "\n"


def main():
    ap = argparse.ArgumentParser(description="生成 M87K U-Boot eMMC 烧录脚本")
    ap.add_argument("--image", required=True, help="完整 eMMC 镜像（.img 或 .img.gz）")
    ap.add_argument("--output-dir", required=True, help="输出目录")
    ap.add_argument("--name", default=None, help="镜像显示名（默认取 basename）")
    args = ap.parse_args()

    if not os.path.isfile(args.image):
        print(f"错误：镜像不存在：{args.image}", file=sys.stderr)
        return 2

    try:
        data = load_image(args.image)
        sector_size, parts = parse_gpt(data)
        if len(data) % UBOOT_BLKSZ:
            print(f"警告：镜像大小 {len(data)} 非 512 整数倍，按向上取整处理", file=sys.stderr)
        total_blks = (len(data) + UBOOT_BLKSZ - 1) // UBOOT_BLKSZ
    except (OSError, ValueError, struct.error) as exc:
        print(f"错误：解析镜像失败：{exc}", file=sys.stderr)
        return 3

    image_name = args.name or os.path.basename(args.image).removesuffix(".gz")
    cmds_name = "emmc-flash-cmds.txt"
    guide_name = "EMMC-FLASH-GUIDE.md"

    os.makedirs(args.output_dir, exist_ok=True)
    cmds_path = os.path.join(args.output_dir, cmds_name)
    guide_path = os.path.join(args.output_dir, guide_name)

    with open(cmds_path, "w", encoding="utf-8") as fh:
        fh.write(build_commands(parts, total_blks, image_name))
    with open(guide_path, "w", encoding="utf-8") as fh:
        fh.write(build_guide(parts, sector_size, total_blks, image_name, cmds_name))

    print(f"已生成：{cmds_path}")
    print(f"已生成：{guide_path}")
    print(f"解析到 {len(parts)} 个分区（GPT 扇区 {sector_size}B，镜像 {total_blks} 块）")
    for p in parts:
        print(f"  {p['name']:10s} LBA={hexs(blk_off(p['byte_offset'])):>10s} "
              f"blks={hexs(p['size_bytes'] // UBOOT_BLKSZ)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
