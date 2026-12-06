#!/bin/sh
# Archive kernel pstore/ramoops crash dumps on boot:
# - Routine console-ramoops-* goes to last-boot/ (does not evict real crashes)
# - Real panic/oops dumps (dmesg-ramoops-*, pmsg-ramoops-*) go to timestamped slots (keep MAX_KEEP=5)
#   and are unlinked from /sys/fs/pstore after verified copy so they do not re-archive every boot.
PSTORE_DIR="/sys/fs/pstore"
ARCHIVE_BASE="/root/pstore-archive"
MAX_KEEP=5

[ -d "$PSTORE_DIR" ] || exit 0
umask 077
mkdir -p "$ARCHIVE_BASE" || exit 1

# Always refresh last-boot console log separately (read-only in pstore, overwritten each warm reboot)
if [ -e "$PSTORE_DIR/console-ramoops-0" ]; then
	mkdir -p "$ARCHIVE_BASE/last-boot"
	cp -a "$PSTORE_DIR"/console-ramoops-* "$ARCHIVE_BASE/last-boot/" 2>/dev/null || true
fi

# Check for actual crash records (dmesg-ramoops-* or pmsg-ramoops-*)
HAS_CRASH=0
for f in "$PSTORE_DIR"/dmesg-ramoops-* "$PSTORE_DIR"/pmsg-ramoops-*; do
	[ -e "$f" ] && { HAS_CRASH=1; break; }
done
[ "$HAS_CRASH" -eq 1 ] || exit 0

TS="$(date +%Y%m%d-%H%M%S)"
DEST="$ARCHIVE_BASE/crash-$TS"
mkdir -p "$DEST" || exit 1

if cp -a "$PSTORE_DIR"/* "$DEST"/ 2>/dev/null; then
	if (cd "$DEST" && rm -f SHA256SUMS SHA256SUMS.tmp && sha256sum * > SHA256SUMS.tmp 2>/dev/null && mv SHA256SUMS.tmp SHA256SUMS); then
		# Unlink removable crash records only after verified copy+checksum
		rm -f "$PSTORE_DIR"/dmesg-ramoops-* "$PSTORE_DIR"/pmsg-ramoops-* 2>/dev/null || true
		logger -t crash-archive "Archived kernel crash dumps to $DEST"
	fi
fi

# Prune old crash-* archives beyond MAX_KEEP (never touches last-boot/)
COUNT=0
for d in $(ls -1dt "$ARCHIVE_BASE"/crash-* 2>/dev/null); do
	COUNT=$((COUNT + 1))
	[ "$COUNT" -gt "$MAX_KEEP" ] && rm -rf "$d"
done
exit 0
