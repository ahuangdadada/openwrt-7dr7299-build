#!/bin/sh
# Archive kernel pstore/ramoops crash dumps on boot (keep latest 5 archives)
PSTORE_DIR="/sys/fs/pstore"
ARCHIVE_BASE="/root/pstore-archive"
MAX_KEEP=5

[ -d "$PSTORE_DIR" ] || exit 0
set -- "$PSTORE_DIR"/*
[ -e "$1" ] || exit 0

TS="$(date +%Y%m%d-%H%M%S)"
DEST="$ARCHIVE_BASE/$TS"
umask 077
mkdir -p "$DEST" || exit 1

if cp -a "$PSTORE_DIR"/* "$DEST"/ 2>/dev/null; then
	(cd "$DEST" && rm -f SHA256SUMS SHA256SUMS.tmp && sha256sum * > SHA256SUMS.tmp 2>/dev/null && mv SHA256SUMS.tmp SHA256SUMS)
	logger -t crash-archive "Archived pstore dumps to $DEST"
fi

# Prune old archives beyond MAX_KEEP
COUNT=0
for d in $(ls -1dt "$ARCHIVE_BASE"/* 2>/dev/null); do
	COUNT=$((COUNT + 1))
	[ "$COUNT" -gt "$MAX_KEEP" ] && rm -rf "$d"
done
exit 0
