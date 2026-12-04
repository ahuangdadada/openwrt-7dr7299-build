# TP-Link TL-7DR7299 v1 · ImmortalWrt 6.6.159 定制云编译项目 (V5 · ~50 MiB 全量加固版)

基于 `padavanonly/immortalwrt-mt798x-6.6` **PR #446（`07525c98`，Linux `6.6.159`，`mediatek/filogic_hwifi_a73`）**，针对 **TP-Link TL-7DR7299 v1**（MT7988A + MT7992 + RTL8372N GSW + RTL8261D 10G）做的精简稳定构建，并补齐了首启动防覆盖、`mt_wifi7`/`mt_hwifi` 固件事件越界防护及 `iwinfo` LuCI 5.2 秒闪存阻塞修复。

## V5 核心定制与修复

1. **WPA3 + 无线 IPv6 根因修复**
   - 继承 PR #446 的 `980-070`（修复 `fill_uni_cmd_wtbl_key_info_struc_v2()` 在开 PMF/WPA3 时丢弃 `WTBL 257` GTK 组播密钥的根因）、`070`（BMC 广播/组播跳过 WED 硬件路径）和 `980-150`（IPv6 MAT/MLDv2 加固）；
   - **显式启用 `BE7200-20260310` 量产 MP 固件**（比现网 `20240805` 新 19 个月），补丁 `005` 剔除 1.76 MiB 产线 `TESTMODE` 固件，并在打包前对 `root-mediatek` 里的最终固件强制核对 SHA256。
2. **首启动防覆盖锁死（修复 V2 全部 5 项 P0 缺陷）**
   - `files/etc/config/cpufreq` + 补丁 `002`：内核与 `cpufreq` 服务双重锁定 `performance`（阻止 `S15cpufreq` 切回 `schedutil`），并关闭 `CONFIG_DEBUG_INFO` / `BTF`、锁死 `CONFIG_KERNEL_DEBUG_FS=y`；
   - 补丁 `004`：同时修改 `turboacc` 默认配置与 `uci-defaults/turboacc`，锁死 `bind_rate='30'` + `tcpcca='bbr'`（阻止首启动降级回 `5` 及 `S90turboacc` 回退 `cubic`）；
   - 补丁 `003` + `files/etc/uci-defaults/zzz-7dr7299-rps`：覆盖 `num_of_wifi=0/1/2` 全分支将中断均衡拆分（`eth_rx0`→CPU0、`mt7992-wed + eth_rx1`→CPU1、`eth_tx + eth_rx2`→CPU2、`eth_rx3 + USB`→CPU3），并锁定 `packet_steering='1'` 防止 `99-default-settings` 设 `'2'` 绕过每核 RPS 隔离；
   - 补丁 `001`：补齐 DTS `ramoops@42ff0000`（64 KiB，`pmsg-size = <0>` 为 `dmesg` 多留 8 KiB，避免 `-ENOSPC`）；`99-7dr7299-tuning.conf` 设 `nf_conntrack_max=131072`。
   - 补丁 `006`（`mt_wifi7`）：修复 `UniEventAllStaUnsolicitHandler` 多无线客户端 softirq 崩溃，并同步加固 `UniEventPerStaUnsolicitHandler`、`UniEventStaRecUnsolicitHandler`、`UniEventPSSyncHandler`、`UniEventMldUnsolicitHandler`、`uni_event_rro_del_chk` 等多处长度下溢与 WCID/TID 越界风险；
   - 补丁 `007`（`iwinfo`）：`mtk_get_hardware_id()` 优先读 `l1profile.dat` 并修复 ARM64 小端序 `Factory` MTD 魔数（`0x7992` 等），解决 LuCI 每次刷新读 16 MiB SPI-NAND 导致卡顿 5.2 秒的问题；
   - 补丁 `008`（`mt_hwifi`）：修复 `mtk_wsys_mld_sta_entry_alloc()` 未判空 `entry->sys_idx` 与 `_wed_tx_mcu_queue()` 缺少 `pskb_may_pull`/`wo_txd->len` 校验。
3. **精简至 ~50 MiB（满速 10G/2.5G + 原生 `mtk-qos` + 刚需服务）**
   - 网口采用最稳的 **方案 A（`rtl837x-gsw` `swconfig` + `rtl8261d` 10G PHY）**，保留完整 HNAT + WED + 原生 10G 硬件 **`mtk-qos`**；
   - 官方 ImmortalWrt 24.10 源内置：**`dnsmasq-full` (`nftset`)**、**AdGuardHome**、**PassWall（`Sing-box` 单核全协议 + Geodata/Geoview，去掉重复的 `Xray` 省 ~9 MiB；Actions 仍可切 `homeproxy`）**、**DDNS-Go**、**WireGuard**、**WOL**；
   - 剔除产线 `TESTMODE` FW、Docker、5G 蜂窝、`nano`/`pciutils`/`usbutils`/`ttyd`/UPnP/Coremark/多余隧道，镜像严格卡在 ≤ 90 MiB 红线（实测目标 ~50 MiB，给 `115.75 MiB` 可用 UBI 留足 60+ MiB `/overlay`）。

---

## 一、云编译（GitHub Actions）

推送到 `main` 自动触发，或在 **Actions → Build TL-7DR7299 v1 → Run workflow** 手动选择：
- `upstream_ref`：默认钉死已审计的 `07525c987cf7d91227c5223b1f8a9dac033c7580`；
- `proxy_suite`：默认 `passwall`（Sing-box 单核），可选 `homeproxy`（更轻 ~42 MiB）/ `both` / `none`；
- `use_be7200_20260310_fw`：`true`；`enable_ramoops`：`true`。

---

## 二、刷机前全量备份与刷入（验证 → 备份 → 执行 → 审计）

1. 在 Windows PowerShell 运行加固版一键备份脚本（动态解析 `Factory`/`fip` MTD、强检 `$LASTEXITCODE` 与双端 SHA256）：
   ```powershell
   .\scripts\backup-router.ps1
   ```
2. 校验下载的 `.itb` 与 `sha256sums.txt` 一致：
   ```powershell
   Get-FileHash .\immortalwrt-*-tplink_tl-7dr7299-v1-squashfs-sysupgrade.itb -Algorithm SHA256
   ```
3. 网线直连路由器 LAN 口，通过 LuCI「系统 → 备份与升级」或 SSH `sysupgrade -n` **不保留配置**刷入。
4. 救砖兜底：断电按住 Reset 上电 5 秒，电脑设 `192.168.1.2/24`，浏览器访问 `http://192.168.1.1`（U-Boot 2025.04）刷回旧版 6.6.94 `.itb`。

---

## 三、刷机后全项实测审计命令

```sh
# 1. 内核、调频锁定、BBR、conntrack、pstore、MT7992 新 FW（无 TESTMODE）
uname -r                                                  # 期望: 6.6.159
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor # 期望: performance
sysctl net.ipv4.tcp_congestion_control net.netfilter.nf_conntrack_max  # 期望: bbr & 131072
ls -la /proc/device-tree/reserved-memory/ramoops@42ff0000 /sys/fs/pstore
strings /lib/firmware/WIFI_RAM_CODE_MT7992_1_1.bin | grep 20260310
ls /lib/firmware/*TESTMODE* 2>/dev/null                   # 期望: 不存在

# 2. 开启 WPA3 (sae / sae-mixed) 后核验 WTBL 257 组播密钥与无线 IPv6
iwpriv rai0 show wtbl=257                                 # 期望: KID!=0, CIPHER_PGTK=4

# 3. 10G/2.5G 链路、HNAT bind_rate=30、IRQ/RPS 均衡、mtk-qos 与 dnsmasq-full
ethtool eth1 | grep -E "Speed|Link"
ethtool eth2 | grep -E "Speed|Link"
uci get turboacc.config.fastpath_mh_eth_hnat_bind_rate turboacc.config.tcpcca  # 期望: 30 / bbr
uci get network.@globals[0].packet_steering               # 期望: 1
cat /proc/interrupts | grep -iE "15100000|mt7992|wed"     # 期望: eth_rx0->CPU0, mt7992-wed->CPU1
cat /sys/kernel/debug/hnat/hook_toggle                    # 期望: 1
/etc/init.d/mtk_qos status
dnsmasq --version | grep -i nftset                        # 期望: 含 nftset
```
