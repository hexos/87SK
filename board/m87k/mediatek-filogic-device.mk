# Widora MangoPi M87K（MediaTek MT7987A / filogic 子目标）
# 本文件由 scripts/apply-board-support.sh 追加到 target/linux/mediatek/image/filogic.mk。
#
# ============================================================================
# 启动链路：已核实 board/m87k/prebuilt/ 下的 FIP 是 M87K 官方 vendor U-Boot。
# ----------------------------------------------------------------------------
# 反编译该 FIP 内嵌 DTB 得到：model="MangoPi M87K"、compatible=mediatek,mt7987、
# mmc@11230000 (8bit eMMC, emmc_45) status=okay、spi@11009800 flash@0 (spi-nand)
# status=okay、PHY@7 / PHY@15、green:sys=GPIO11 —— 与 M87K V1 方框图逐项吻合。
# 即：文件名虽沿用 m87x，但内容就是 M87K 的引导固件，DDR 参数/板级配置正确。
# BL2 头为 SDMMC_BOOT（sdmmc-comb），属 MMC 大类，覆盖 eMMC 启动。
# 因此本配方直接复用这两个 vendor 二进制，是「最贴近 M87K 硬件」的启动组合。
# 形式化验证见 docs/M87K-PORTING-NOTES.md 第 4 节。
# ============================================================================
#
# GPT 分区布局沿用 vendor 固件已验证的顺序（sdmmc-comb / eMMC user area）：
#   bl2(4M@17k) / ubootenv(512k@4M) / factory(2M@4608k) /
#   fip(4M@6656k) / kernel(20M@12M, Linux FIT) / rootfs(32M 起)
# kernel 分区放“内核 + DTB”的 FIT；rootfs 分区放独立 squashfs，
# 内核 cmdline 用 root=PARTLABEL=rootfs rootwait。

define Build/m87k-gpt
	cp $@ $@.tmp 2>/dev/null || true
	ptgen -g -o $@.tmp -a 1 -l 1024 \
		-H \
		-t 0x83 -N bl2		-r	-p 4079k@17k \
		-t 0x83 -N ubootenv	-r	-p 512k@4M \
		-t 0x83 -N factory	-r	-p 2M@4608k \
		-t 0xef -N fip		-r	-p 4M@6656k \
		-t 0x2e -N kernel	-r	-p 20M@12M \
		-t 0x83 -N rootfs	-r	-p $(CONFIG_TARGET_ROOTFS_PARTSIZE)M@32M
	cat $@.tmp >> $@
	rm $@.tmp
endef

define Build/m87k-bl2
	cat $(TOPDIR)/board-support/m87k/mt7987-sdmmc-comb-bl2.img >> $@
endef

define Build/m87k-fip
	cat $(TOPDIR)/board-support/m87k/mt7987_m87k-u-boot.fip >> $@
endef

define Build/append-rootfs-squashfs
	cat $(KDIR)/root.squashfs >> $@
endef

define Device/widora_mangopi-m87k
  DEVICE_VENDOR := Widora
  DEVICE_MODEL := MangoPi M87K V1
  DEVICE_DTS := mt7987a-widora-mangopi-m87k
  DEVICE_DTC_FLAGS := --pad 4096
  DEVICE_DTS_DIR := ../dts
  DEVICE_DTS_LOADADDR := 0x4ff00000
  DEVICE_PACKAGES := kmod-usb3 kmod-phy-realtek mt7987-2p5g-phy-firmware \
	kmod-nvme kmod-usb-storage kmod-usb-storage-uas kmod-scsi-core \
	kmod-fs-ext4 kmod-fs-vfat kmod-fs-exfat kmod-fs-f2fs \
	e2fsprogs mkf2fs dosfstools f2fs-tools block-mount \
	kmod-mtd-rw kmod-i2c-core kmod-spi-dev
  KERNEL_LOADADDR := 0x40000000
  KERNEL := kernel-bin | libdeflate-gzip
  KERNEL_INITRAMFS := kernel-bin | lzma | \
	fit lzma $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd | pad-to 64k
  KERNEL_INITRAMFS_SUFFIX := -recovery.itb
  # metadata 校验：supported_devices 必须覆盖"设备上当前固件"的 board_name，
  # 否则 LuCI 报 "Device xxx not supported by this image" 而拒绝升级。
  #   - widora,mangopi-m87k : 本仓库 DTS 的 compatible / DEVICE_NAME 转换值
  #   - mangopi,m87k        : ImmortalWrt 官方 M87K 固件的 board name（实测设备
  #                           出厂/参考固件即此名，见资料库参考 sysupgrade.bin 的
  #                           CONTROL BOARD=mangopi,m87k），必须兼容才能从它升级过来
  #   - mangopi,m87k-v1     : 同一官方固件的带版本别名，一并纳入以免个别构建命名差异
  # DEVICE_NAME 用下划线（widora_mangopi-m87k）会自动转成 widora,mangopi-m87k。
  SUPPORTED_DEVICES += widora,mangopi-m87k mangopi,m87k mangopi,m87k-v1
  IMAGES := kernel.itb sysupgrade.bin
  IMAGE/kernel.itb := append-kernel | fit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb
  # LuCI 后台上传升级用：标准 sysupgrade-tar（CONTROL + kernel FIT + root squashfs）。
  # kernel 复用已生成的 kernel.itb（含 DTB 的 FIT），不能直接喂裸 gzip 内核，否则
  # U-Boot 从 kernel 分区启动时拿不到 DTB。用 append-image 把 FIT 放进 $@ 后再
  # sysupgrade-tar kernel=$$$$@ 打包。device 端由 lib/upgrade/platform.sh 的
  # emmc_do_upgrade 按 GPT 分区标签 kernel/rootfs 分别写入（与 airpi 同款）。
  IMAGE/sysupgrade.bin := append-image squashfs-kernel.itb | \
	sysupgrade-tar kernel=$$$$@ | append-metadata
  ARTIFACTS := squashfs-sdcard.img.gz
  ARTIFACT/squashfs-sdcard.img.gz := m87k-gpt sdmmc | pad-to 17k | m87k-bl2 | pad-to 6656k | m87k-fip | pad-to 12M | append-image squashfs-kernel.itb | pad-to 32M | append-rootfs-squashfs | check-size | libdeflate-gzip
ifeq ($(DUMP),)
  IMAGE_SIZE := $$(shell expr 32 + $$(CONFIG_TARGET_ROOTFS_PARTSIZE))m
endif
endef
TARGET_DEVICES += widora_mangopi-m87k
