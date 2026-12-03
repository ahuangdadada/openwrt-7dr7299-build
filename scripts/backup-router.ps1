<#
.SYNOPSIS
  Pre-flash full backup script for TP-Link TL-7DR7299 v1 (192.168.6.1).
  Follows Verify -> Backup -> Execute -> Audit: backs up /etc config, Factory (mtd2),
  fip (mtd3), AdGuardHome config, /srv/wol, and verifies SHA256 hashes.
#>
param(
  [string]$RouterHost = "root@192.168.6.1",
  [string]$SshKey = "C:\Users\1\Documents\deepseek-harness\default-workspace\id_ed25519_router",
  [string]$BackupRoot = (Join-Path (Split-Path -Parent $PSScriptRoot) "backups")
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $SshKey)) {
  throw "SSH private key not found: $SshKey"
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$dest = Join-Path $BackupRoot "7dr7299-$stamp"
New-Item -ItemType Directory -Force -Path $dest | Out-Null
Write-Host "Backup directory: $dest" -ForegroundColor Cyan

function Invoke-RouterSh([string]$Script) {
  $Script | ssh -i $SshKey -o BatchMode=yes -o ConnectTimeout=8 $RouterHost "tr -d '\r' | sh -s"
}

Write-Host "[1/5] Recording router baseline metadata & package list..."
Invoke-RouterSh @'
echo "=== openwrt_release ==="
cat /etc/openwrt_release 2>/dev/null
echo "=== uname ==="
uname -a
echo "=== mtd ==="
cat /proc/mtd
echo "=== opkg ==="
opkg list-installed
'@ | Out-File -Encoding utf8 (Join-Path $dest "baseline-info.txt")

Write-Host "[2/5] Creating remote sysupgrade backup + Factory(mtd2) + fip(mtd3) + /srv/wol archive..."
$remoteHashes = Invoke-RouterSh @'
set -e
rm -rf /tmp/pre_flash_backup
mkdir -p /tmp/pre_flash_backup
sysupgrade -b /tmp/pre_flash_backup/sysupgrade-etc-backup.tar.gz
dd if=/dev/mtd2 of=/tmp/pre_flash_backup/mtd2-Factory.bin bs=131072 2>/dev/null
dd if=/dev/mtd3 of=/tmp/pre_flash_backup/mtd3-fip.bin bs=131072 2>/dev/null
uci export > /tmp/pre_flash_backup/uci-export.txt
[ -f /etc/adguardhome.yaml ] && cp -a /etc/adguardhome.yaml /tmp/pre_flash_backup/adguardhome.yaml
if [ -d /srv/wol ]; then
  tar -czf /tmp/pre_flash_backup/srv-wol.tar.gz -C / srv/wol
fi
cd /tmp/pre_flash_backup
sha256sum * > remote-sha256sums.txt
cat remote-sha256sums.txt
'@
$remoteHashes | Out-File -Encoding ascii (Join-Path $dest "remote-sha256sums.txt")

Write-Host "[3/5] Downloading backup files via SCP..."
scp -i $SshKey -o BatchMode=yes "${RouterHost}:/tmp/pre_flash_backup/*" "$dest/"

Write-Host "[4/5] Cleaning temporary backup staging directory on router..."
Invoke-RouterSh "rm -rf /tmp/pre_flash_backup" | Out-Null

Write-Host "[5/5] Verifying local vs remote SHA256 checksums..."
$failed = $false
Get-Content (Join-Path $dest "remote-sha256sums.txt") | ForEach-Object {
  if ($_ -match '^([0-9a-fA-F]{64})\s+(.+)$') {
    $expected = $Matches[1].ToLower()
    $name = $Matches[2].Trim()
    $localPath = Join-Path $dest $name
    if (-not (Test-Path $localPath)) {
      Write-Error "Missing downloaded file: $name"
      $failed = $true
    } else {
      $actual = (Get-FileHash $localPath -Algorithm SHA256).Hash.ToLower()
      if ($actual -ne $expected) {
        Write-Error "SHA256 mismatch for ${name}: expected=$expected actual=$actual"
        $failed = $true
      } else {
        Write-Host "  OK  $name ($actual)" -ForegroundColor Green
      }
    }
  }
}

if ($failed) {
  throw "Backup integrity verification FAILED!"
}
Write-Host "`nAll backups downloaded and SHA256-verified at: $dest" -ForegroundColor Green
