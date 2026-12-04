#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OPENWRT_DIR="${1:?Usage: customize.sh <openwrt-dir>}"
PROXY_SUITE="${PROXY_SUITE:-passwall}"
USE_NEW_FW="${USE_NEW_FW:-true}"
ENABLE_RAMOOPS="${ENABLE_RAMOOPS:-true}"

echo "=== [1/5] Verify required PR #446 WPA3/IPv6/FW/SMP assets ==="
required_files=(
  "target/linux/mediatek/dts/mt7988a-tplink-tl-7dr7299-v1.dts"
  "target/linux/mediatek/filogic_hwifi_a73/config-6.6"
  "package/mtk/drivers/mt_wifi7/patches/980-070-mt_wifi7-fix-wtbl-group-key-and-allgen-security.patch"
  "package/mtk/drivers/mt_wifi7/patches/980-150-mt_wifi7-harden-ipv6-mat-mldv2-and-exthdr.patch"
  "package/mtk/drivers/mt_hwifi/patches/070-mt_hwifi-skip-wed-hnat-hook-on-bmc-tx.patch"
  "package/mtk/drivers/mt_hwifi/files/BE7200-20260310/WIFI_RAM_CODE_MT7992_1_1.bin"
  "package/mtk/applications/mtk-qos/Makefile"
  "package/mtk/applications/mtk-smp/files/smp.sh"
  "package/mtk/applications/luci-app-turboacc-mtk/root/etc/config/turboacc"
)
for rel in "${required_files[@]}"; do
  if [[ ! -f "${OPENWRT_DIR}/${rel}" ]]; then
    echo "ERROR: Missing expected PR #446 file: ${rel}" >&2
    exit 1
  fi
done
echo "All required PR #446 baseline files present."

echo "=== [2/5] Apply custom patches ==="
pushd "${OPENWRT_DIR}" >/dev/null

if [[ "${ENABLE_RAMOOPS}" == "true" ]]; then
  echo "Applying 001-dts-7dr7299-add-ramoops.patch ..."
  git apply --check "${REPO_ROOT}/patches/001-dts-7dr7299-add-ramoops.patch"
  git apply "${REPO_ROOT}/patches/001-dts-7dr7299-add-ramoops.patch"
else
  echo "Skipping ramoops DTS patch (ENABLE_RAMOOPS=false)."
fi

for patch in \
  002-kernel-6.6-performance-no-debug.patch \
  003-mtk-smp-7dr7299-irq-balance.patch \
  004-turboacc-bind-rate-30.patch; do
  echo "Applying ${patch} ..."
  git apply --check "${REPO_ROOT}/patches/${patch}"
  git apply "${REPO_ROOT}/patches/${patch}"
done

echo "=== [3/5] Install custom rootfs overlay (umask 022) ==="
if [[ -d "${REPO_ROOT}/files" ]]; then
  umask 022
  mkdir -p "${OPENWRT_DIR}/files"
  cp -a "${REPO_ROOT}/files/." "${OPENWRT_DIR}/files/"
  find "${OPENWRT_DIR}/files" -type d -exec chmod 0755 {} +
  find "${OPENWRT_DIR}/files" -type f -exec chmod 0644 {} +
fi

echo "=== [4/5] Prepare .config (PROXY_SUITE=${PROXY_SUITE}, USE_NEW_FW=${USE_NEW_FW}) ==="
cp "${REPO_ROOT}/configs/tl-7dr7299-v1.config" "${OPENWRT_DIR}/.config"

if [[ "${USE_NEW_FW}" != "true" ]]; then
  sed -i 's/^CONFIG_MTK_HWIFI_FW_BE7200=y/# CONFIG_MTK_HWIFI_FW_BE7200 is not set/' .config
  sed -i 's/^CONFIG_MTK_HWIFI_FW_BE7200_20260310=y/# CONFIG_MTK_HWIFI_FW_BE7200_20260310 is not set/' .config
fi

case "${PROXY_SUITE}" in
  passwall)
    echo "Proxy suite: PassWall (Xray + Sing-box)"
    ;;
  homeproxy)
    echo "Proxy suite: HomeProxy (Sing-box)"
    sed -i 's/^CONFIG_PACKAGE_luci-app-passwall/# CONFIG_PACKAGE_luci-app-passwall/' .config
    sed -i 's/^CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y/# CONFIG_PACKAGE_luci-i18n-passwall-zh-cn is not set/' .config
    cat >> .config <<'EOF'
CONFIG_PACKAGE_luci-app-homeproxy=y
CONFIG_PACKAGE_luci-i18n-homeproxy-zh-cn=y
EOF
    ;;
  both)
    echo "Proxy suite: PassWall + HomeProxy"
    cat >> .config <<'EOF'
CONFIG_PACKAGE_luci-app-homeproxy=y
CONFIG_PACKAGE_luci-i18n-homeproxy-zh-cn=y
EOF
    ;;
  none)
    echo "Proxy suite: None"
    sed -i 's/^CONFIG_PACKAGE_luci-app-passwall/# CONFIG_PACKAGE_luci-app-passwall/' .config
    sed -i 's/^CONFIG_PACKAGE_luci-i18n-passwall-zh-cn=y/# CONFIG_PACKAGE_luci-i18n-passwall-zh-cn is not set/' .config
    ;;
  *)
    echo "ERROR: Unsupported PROXY_SUITE=${PROXY_SUITE}" >&2
    exit 1
    ;;
esac

env -u MAKEFLAGS make defconfig

echo "=== [5/5] Fail-fast audit of resolved .config & patched files ==="
must_have_config=(
  '^CONFIG_TARGET_mediatek_filogic_hwifi_a73_DEVICE_tplink_tl-7dr7299-v1=y$'
  '^CONFIG_KERNEL_DEBUG_FS=y$'
  '^CONFIG_PACKAGE_dnsmasq-full=y$'
  '^CONFIG_PACKAGE_dnsmasq_full_nftset=y$'
  '^CONFIG_PACKAGE_mtk-qos=y$'
  '^CONFIG_PACKAGE_adguardhome=y$'
  '^CONFIG_PACKAGE_luci-app-ddns-go=y$'
)
for pat in "${must_have_config[@]}"; do
  grep -q "${pat}" .config || {
    echo "ERROR: Required .config line missing after defconfig: ${pat}" >&2
    exit 1
  }
done
if grep -q '^CONFIG_PACKAGE_dnsmasq=y$' .config; then
  echo "ERROR: Minimal dnsmasq is still enabled alongside dnsmasq-full!" >&2
  exit 1
fi
if [[ "${USE_NEW_FW}" == "true" ]]; then
  grep -q '^CONFIG_MTK_HWIFI_FW_BE7200=y$' .config && grep -q '^CONFIG_MTK_HWIFI_FW_BE7200_20260310=y$' .config || {
    echo "ERROR: BE7200-20260310 firmware option dropped by defconfig!" >&2
    exit 1
  }
fi
grep -q '^CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y$' target/linux/mediatek/filogic_hwifi_a73/config-6.6 || {
  echo "ERROR: Kernel CPUFreq default governor is not performance!" >&2
  exit 1
}
grep -q '^# CONFIG_DEBUG_INFO is not set$' target/linux/mediatek/filogic_hwifi_a73/config-6.6 || {
  echo "ERROR: Kernel DEBUG_INFO is still enabled!" >&2
  exit 1
}
grep -q 'CPU1_AFFINITY="\$wifi1_irq \$eth_rx1"' package/mtk/applications/mtk-smp/files/smp.sh || {
  echo "ERROR: mtk-smp IRQ balance patch not reflected in smp.sh!" >&2
  exit 1
}
grep -q "option fastpath_mh_eth_hnat_bind_rate '30'" package/mtk/applications/luci-app-turboacc-mtk/root/etc/config/turboacc || {
  echo "ERROR: turboacc bind_rate=30 patch not reflected!" >&2
  exit 1
}

echo "Pre-build configuration audit PASSED."
popd >/dev/null
