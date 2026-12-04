<#
.SYNOPSIS
  Pre-flash full backup script for TP-Link TL-7DR7299 v1 (192.168.6.1).
  Follows Verify -> Backup -> Execute -> Audit:
  - Strict native exit-code checks on ssh/scp
  - Dynamic /proc/mtd lookup by partition label ("Factory", "fip")
  - Backs up /etc sysupgrade bundle, Factory, fip, uci export, custom scripts/tokens/AGH lists/WOL CGI
  - Verifies SHA256 checksums for every mandatory file (fails closed if any missing or count < 4)
#>
param(
  [string]$RouterHost = "root@192.168.6.1",
  [string]$SshKey = (Join-Path $HOME ".ssh\id_ed25519_router"),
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

function Invoke-RouterSh([string]$Script, [string]$StepName) {
  $output = $Script | ssh -i $SshKey -o BatchMode=yes -o ConnectTimeout=8 $RouterHost "tr -d '\r' | sh -s"
  if ($LASTEXITCODE -ne 0) {
    throw "SSH step '$StepName' failed with exit code $LASTEXITCODE"
  }
  return $output
}

Write-Host "[1/5] Recording router baseline metadata, IRQs, and package list..."
$baseline = Invoke-RouterSh -StepName "baseline-metadata" -Script @'
set -e
echo "=== openwrt_release ==="
cat /etc/openwrt_release 2>/dev/null
echo "=== uname ==="
uname -a
echo "=== mtd ==="
cat /proc/mtd
echo "=== interrupts (eth/mt7992) ==="
cat /proc/interrupts | grep -iE "15100000|mt7992|wed|pcie" || true
echo "=== opkg ==="
opkg list-installed
'@
$baseline | Out-File -Encoding utf8 (Join-Path $dest "baseline-info.txt")

Write-Host "[2/5] Creating remote sysupgrade backup + Factory + fip + custom assets bundle..."
$remoteHashes = Invoke-RouterSh -StepName "remote-backup" -Script @'
set -e
rm -rf /tmp/pre_flash_backup
mkdir -p /tmp/pre_flash_backup

FACTORY_MTD="$(awk -F: '/"Factory"/{print $1; exit}' /proc/mtd)"
FIP_MTD="$(awk -F: '/"fip"/{print $1; exit}' /proc/mtd)"
[ -n "$FACTORY_MTD" ] && [ -e "/dev/$FACTORY_MTD" ] || { echo "ERROR: Factory MTD partition not found" >&2; exit 1; }
[ -n "$FIP_MTD" ] && [ -e "/dev/$FIP_MTD" ] || { echo "ERROR: fip MTD partition not found" >&2; exit 1; }

sysupgrade -b /tmp/pre_flash_backup/sysupgrade-etc-backup.tar.gz
dd if="/dev/$FACTORY_MTD" of=/tmp/pre_flash_backup/mtd-Factory.bin bs=131072 2>/dev/null
dd if="/dev/$FIP_MTD" of=/tmp/pre_flash_backup/mtd-fip.bin bs=131072 2>/dev/null
uci export > /tmp/pre_flash_backup/uci-export.txt

# Collect custom scripts, tokens, local AGH lists, WOL CGI, cron, and rc.local
# (excludes 10 MiB /etc/agh/AdGuardHome.gz since AdGuardHome is built into new image)
CUSTOM_PATHS=""
for p in \
  srv/wol \
  etc/wol-wake.token \
  etc/ddns-dynv6.sh \
  etc/ddns-dynv6.token \
  etc/agh/update-lists.sh \
  etc/agh/lists \
  etc/rc.local \
  etc/crontabs/root \
  etc/sysupgrade.conf \
  etc/dropbear/authorized_keys; do
  [ -e "/$p" ] && CUSTOM_PATHS="$CUSTOM_PATHS $p"
done
if [ -n "$CUSTOM_PATHS" ]; then
  tar -czf /tmp/pre_flash_backup/custom-assets-preserved.tar.gz -C / $CUSTOM_PATHS
fi

cd /tmp/pre_flash_backup
sha256sum * > remote-sha256sums.txt
cat remote-sha256sums.txt
'@
$remoteHashes | Out-File -Encoding ascii (Join-Path $dest "remote-sha256sums.txt")

Write-Host "[3/5] Downloading backup files via legacy SCP (-O, Dropbear compatible)..."
scp -O -i $SshKey -o BatchMode=yes "${RouterHost}:/tmp/pre_flash_backup/*" "$dest/"
if ($LASTEXITCODE -ne 0) {
  throw "SCP download failed with exit code $LASTEXITCODE"
}

Write-Host "[4/5] Cleaning temporary backup staging directory on router..."
Invoke-RouterSh -StepName "remote-cleanup" -Script "rm -rf /tmp/pre_flash_backup" | Out-Null

Write-Host "[5/5] Verifying local vs remote SHA256 checksums..."
$verifiedFiles = @{}
$errors = New-Object System.Collections.Generic.List[string]
Get-Content (Join-Path $dest "remote-sha256sums.txt") | ForEach-Object {
  if ($_ -match '^([0-9a-fA-F]{64})\s+(.+)$') {
    $expected = $Matches[1].ToLower()
    $name = $Matches[2].Trim()
    $localPath = Join-Path $dest $name
    if (-not (Test-Path $localPath)) {
      $msg = "Missing downloaded file: $name"
      Write-Warning $msg
      $errors.Add($msg)
    } elseif ((Get-Item $localPath).Length -eq 0) {
      $msg = "Zero-byte backup file: $name"
      Write-Warning $msg
      $errors.Add($msg)
    } else {
      $actual = (Get-FileHash $localPath -Algorithm SHA256).Hash.ToLower()
      if ($actual -ne $expected) {
        $msg = "SHA256 mismatch for ${name}: expected=$expected actual=$actual"
        Write-Warning $msg
        $errors.Add($msg)
      } else {
        $verifiedFiles[$name] = $actual
        Write-Host "  OK  $name ($actual)" -ForegroundColor Green
      }
    }
  }
}

$required = @("sysupgrade-etc-backup.tar.gz", "mtd-Factory.bin", "mtd-fip.bin", "uci-export.txt")
foreach ($req in $required) {
  if (-not $verifiedFiles.ContainsKey($req)) {
    $msg = "Mandatory backup artifact missing from SHA256 verification: $req"
    Write-Warning $msg
    $errors.Add($msg)
  }
}

if ($errors.Count -gt 0 -or $verifiedFiles.Count -lt $required.Count) {
  throw ("Backup integrity verification FAILED (verified={0}, errors={1}):`n - {2}" -f $verifiedFiles.Count, $errors.Count, ($errors -join "`n - "))
}
Write-Host "`nAll $($verifiedFiles.Count) backup artifacts downloaded and SHA256-verified at: $dest" -ForegroundColor Green
