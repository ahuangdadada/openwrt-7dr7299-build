# TP-Link TL-7DR7299 v1 · ImmortalWrt 6.6.159 定制云编译项目

基于 `padavanonly/immortalwrt-mt798x-6.6` **PR #446（`07525c98`，Linux `6.6.159`，`mediatek/filogic_hwifi_a73`）**，针对 **TP-Link TL-7DR7299 v1**（MT7988A + MT7992 + RTL8372N GSW + RTL8261D 10G）做的专属稳定精简与修复构建。

## 核心定制内容

1. **WPA3 + 无线 IPv6 根因修复**
   - 继承 PR #446 的 `980-070`（修复 `fill_uni_cmd_wtbl_key_info_struc_v2()` 在开 PMF/WPA3 时丢弃 `WTBL 257` GTK 组播密钥的根因）、`070`（BMC 广播/组播跳过 WED 硬件路径）和 `980-150`（IPv6 MAT/MLDv2 加固）；
   - **显式启用仓库内置的 `BE7200-20260310` 量产 MP 固件**（比旧版 `20240805` 新 19 个月），并在编译后自动核对打包进去的固件 SHA256，防止静默退回旧版。
2. **更稳更干净的 6.6.159 精简固件**
   - `patches/002-kernel-6.6-performance-no-debug.patch`：将默认 CPU 调频固化为 `performance`（规避 `schedutil` 高频跳频硬重启隐患，保留 100°C 被动温控），关闭 `CONFIG_DEBUG_INFO`；
   - `patches/001-dts-7dr7299-add-ramoops.patch`：在 7DR7299 DTS 补齐 `ramoops@42ff0000`（64 KiB，与 U-Boot 2025.04 对齐），确保崩溃日志落入 `/sys/fs/pstore/`；
   - `patches/003-mtk-smp-7dr7299-irq-balance.patch`：拆分 MT7988 单卡 MT7992 中断亲和性（`eth_rx0` → CPU0，`mt7992-wed` → CPU1，`eth_tx` → CPU2，`eth_rx3/USB` → CPU3），解决默认全挤 CPU0 的问题；
   - `patches/004-turboacc-bind-rate-30.patch`：将默认 HNAT `bind_rate` 调为 `30`（与 PassWall/DNS 短连接更友好），并固化 `nf_conntrack_max=65536` 与 `CONFIG_KERNEL_DEBUG_FS=y`；
   - 剔除 Docker、5G 蜂窝、UPnP、Coremark、464xlat/ds-lite/vxlan 等冗余组件。
3. **满速 10G/2.5G + 原生 `mtk-qos` + 常用服务**
   - 网口采用最稳的 **方案 A（`rtl837x-gsw` `swconfig` + `rtl8261d` 10G PHY）**，保留完整 HNAT + WED；
   - 内置原生 **10G 硬件 `mtk-qos`**（NETSYS v3 PCE+PPE+QDMA+WED，不关 HNAT）；
   - 官方 ImmortalWrt 24.10 源直接编入：**`dnsmasq-full` (`nftset`)**、**AdGuardHome**、**PassWall（Xray + Sing-box，可在 Actions 页面切换 HomeProxy）**、**DDNS-Go**、**WireGuard**、**WOL**、**TTYD**。

---

## 一、推送到 GitHub 并触发云编译

```powershell
cd C:\Users\1\.gemini\antigravity\scratch\openwrt-7dr7299-build
git init -b main
git add .
git commit -m "feat: initial TL-7DR7299 v1 6.6.159 optimized build"
# 替换为你的空 GitHub 仓库地址
git remote add origin https://github.com/<你的用户名>/openwrt-7dr7299-build.git
git push -u origin main
```

推送完成后，打开仓库的 **Actions → Build TL-7DR7299 v1 → Run workflow**：
- `upstream_ref`：默认已钉死在已审计的 `07525c987cf7d91227c5223b1f8a9dac033c7580`（后续 PR #446 合并后可改填 `openwrt-24.10-6.6`）；
- `proxy_suite`：默认 `passwall`（可选 `homeproxy` / `both` / `none`）；
- `use_be7200_20260310_fw`：保持 `true`；
- `enable_ramoops`：保持 `true`。

编译完成后在 **Releases**（或 Workflow Artifacts）下载：
- `immortalwrt-mediatek-filogic_hwifi_a73-tplink_tl-7dr7299-v1-squashfs-sysupgrade.itb`
- `sha256sums.txt`

---

## 二、刷机前必须先备份（验证 → 备份 → 执行 → 审计）

1. 在 Windows PowerShell 运行一键备份脚本（自动校验 SHA256）：
   ```powershell
   .\scripts\backup-router.ps1
   ```
   备份文件包含 `/etc` 配置、`Factory (mtd2)`、`fip (mtd3)`、`adguardhome.yaml` 和 `/srv/wol`。
2. 校验下载的 `.itb` 镜像哈希与 `sha256sums.txt` 一致：
   ```powershell
   Get-FileHash .\immortalwrt-*-tplink_tl-7dr7299-v1-squashfs-sysupgrade.itb -Algorithm SHA256
   ```
3. **刷机（不保留配置）**：
   - 网线直连路由器，在 LuCI「系统 → 备份与升级」上传 `squashfs-sysupgrade.itb`，**务必取消勾选“保留配置”**；
   - 或通过 SSH 上传到 `/tmp/` 后执行 `sysupgrade -n /tmp/immortalwrt-...-sysupgrade.itb`。
4. **救砖兜底**：
   - 若启动异常，断电按住 Reset 键上电 5 秒，电脑设静态 IP `192.168.1.2/24`，浏览器访问 `http://192.168.1.1`（U-Boot 2025.04 Web 恢复）刷回旧版 6.6.94 闭源 `.itb` 即可。

---

## 三、刷机后实测审计清单

```sh
# 1. 核验内核、调频、pstore 与 MT7992 新 FW 版本
uname -r                                                  # 期望: 6.6.159
cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor # 期望: performance
ls -la /proc/device-tree/reserved-memory/ramoops@42ff0000 /sys/fs/pstore
strings /lib/firmware/WIFI_RAM_CODE_MT7992_1_1.bin | grep 20260310

# 2. 开启 WPA3 (sae / sae-mixed) 后核验 WTBL 257 组播密钥与无线 IPv6
iwpriv rai0 show wtbl=257                                 # 期望: KID!=0, CIPHER_PGTK=4 (不再卡在 0)
# 在无线终端测试 IPv4 ARP、IPv6 网关连通性与 mDNS/隔空投送

# 3. 核验 10G/2.5G 链路、HNAT、IRQ 均衡与 mtk-qos
ethtool eth1 | grep -E "Speed|Link"
ethtool eth2 | grep -E "Speed|Link"
cat /proc/interrupts | grep -iE "15100000|mt7992|wed"     # 期望: eth_rx0 在 CPU0，mt7992-wed 在 CPU1
cat /sys/kernel/debug/hnat/hook_toggle                    # 期望: 1
/etc/init.d/mtk_qos status
dnsmasq --version | grep -i nftset                        # 期望: 含 nftset 支持
```
