#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""生成器冒烟测试：构造一个符合 M87K GPT 布局的合成镜像，验证解析与命令输出。"""
import gzip
import os
import struct
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GEN = os.path.join(ROOT, "scripts", "gen-emmc-flash-script.py")

# 期望的分区布局（GPT 扇区 1024B，LBA 以 1024B 为单位）
# 名称, 起始 LBA(1024B), 结束 LBA(1024B), 期望 U-Boot LBA(512B), 期望块数
LAYOUT = [
    ("bl2",     17,    4095, 0x22,    0x1fde),
    ("fip",     6656,  8703, 0x3400,  0x1000),
    ("kernel",  12288, 32767, 0x6000, 0xa000),
    ("rootfs",  32768, 40959, 0x10000, 0x4000),
]


def make_gpt_image(path, gz=False):
    ss = 1024
    size = 40 * 1024 * 1024
    buf = bytearray(size)
    buf[510:512] = b"\x55\xaa"
    hdr = ss
    buf[hdr:hdr + 8] = b"EFI PART"
    struct.pack_into("<Q", buf, hdr + 0x48, 2)
    struct.pack_into("<I", buf, hdr + 0x50, 128)
    struct.pack_into("<I", buf, hdr + 0x54, 128)
    entries = 2 * ss
    for i, (name, start, end, _lba, _cnt) in enumerate(LAYOUT):
        off = entries + i * 128
        buf[off:off + 4] = b"\x83\x00\x00\x00"
        struct.pack_into("<Q", buf, off + 0x20, start)
        struct.pack_into("<Q", buf, off + 0x28, end)
        buf[off + 0x38:off + 0x38 + len(name) * 2] = name.encode("utf-16-le")
    # 备份 GPT header：确认解析器取的是正本（第一个 EFI PART）
    backup = size - ss
    buf[backup:backup + 8] = b"EFI PART"
    struct.pack_into("<Q", buf, backup + 0x48, size // ss - 33)
    struct.pack_into("<I", buf, backup + 0x50, 128)
    struct.pack_into("<I", buf, backup + 0x54, 128)

    if gz:
        with gzip.open(path, "wb") as fh:
            fh.write(buf)
    else:
        with open(path, "wb") as fh:
            fh.write(buf)


def run_case(gz):
    with tempfile.TemporaryDirectory() as d:
        img = os.path.join(d, "test.img.gz" if gz else "test.img")
        make_gpt_image(img, gz=gz)
        out = os.path.join(d, "out")
        r = subprocess.run(
            [sys.executable, GEN, "--image", img, "--output-dir", out],
            capture_output=True, text=True,
        )
        assert r.returncode == 0, f"生成器失败({gz=}): {r.stderr}"
        cmds = open(os.path.join(out, "emmc-flash-cmds.txt"), encoding="utf-8").read()
        guide = open(os.path.join(out, "EMMC-FLASH-GUIDE.md"), encoding="utf-8").read()
        assert "mmc write $loadaddr 0 0x14000" in cmds, "整镜像写入命令缺失"
        assert "tftpboot $loadaddr" in cmds, "一行流缺少 TFTP 载入"
        assert "`ums`" in guide and "`fatload`" in guide, "指南缺少 U-Boot 能力实证结论"
        assert "loady" in guide, "指南缺少串口载入方式"
        for name, _start, _end, lba, cnt in LAYOUT:
            assert f"# --- {name} ---" in cmds, f"缺少分区 {name}"
            assert f"mmc write $paddr 0x{lba:x} 0x{cnt:x}" in cmds, \
                f"分区 {name} 的 LBA/块数错误"
            assert f"`{name}`" in guide, f"指南缺少分区 {name}"
        print(f"  {'gzip' if gz else 'plain'} 镜像：{len(LAYOUT)} 个分区命令校验通过")


def main():
    print("eMMC 烧录脚本生成器冒烟测试：")
    run_case(gz=False)
    run_case(gz=True)
    print("全部通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
