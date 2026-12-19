#!/usr/bin/env bash
# Switches the two NAS NFS lines in /etc/fstab (host-bootstrap section 3b) to
# systemd automounts, then moves each share over without a reboot when it is
# not in use. Safe to run again: lines that already carry the options are left
# alone, and a share already on its automount is skipped.
#
# Why (2026-12-15 18:10 CST): after a basement power loss the homelab booted
# before the gateway and switch were up. Both boot-time NFS mounts failed with
# "Network is unreachable" and nothing retried them for 2.5 days: restic failed
# every night, and minecraft-backup bound an empty local folder at
# /mnt/mimir-backups/minecraft, so its archives stayed local. With
# x-systemd.automount the mount happens at first use and is retried on every
# later use, and nothing can write into the bare folder under the mount point.
#
# Usage: sudo scripts/nas_automount.sh     (or --print to show the new fstab)
set -euo pipefail
FSTAB=${FSTAB:-/etc/fstab}
OPTS=_netdev,x-systemd.automount,x-systemd.mount-timeout=30s
MOUNTS="/mnt/mimir-backups /mnt/mimir-retrogames"

# fstab on stdin, new fstab on stdout. Only NFS lines for MOUNTS change.
rewrite() {
  awk -v opts="$OPTS" -v mps="$MOUNTS" '
    BEGIN { n = split(mps, a, " "); for (i = 1; i <= n; i++) want[a[i]] = 1 }
    $1 !~ /^#/ && ($2 in want) && $3 ~ /^nfs4?$/ && $4 !~ /x-systemd\.automount/ { $4 = $4 "," opts }
    { print }'
}

if [ "${1:-}" = --print ]; then rewrite < "$FSTAB"; exit 0; fi
[ "$(id -u)" = 0 ] || { echo "nas_automount: run as root: sudo $0" >&2; exit 1; }

new=$(mktemp); trap 'rm -f "$new"' EXIT
rewrite < "$FSTAB" > "$new"
if cmp -s "$FSTAB" "$new"; then
  echo "nas_automount: $FSTAB already has the automount options"
else
  findmnt --verify --tab-file "$new" >/dev/null
  cp -p "$FSTAB" "$FSTAB.bak-$(date +%Y%m%d-%H%M%S)"
  cat "$new" > "$FSTAB"
  systemctl daemon-reload
  echo "nas_automount: $FSTAB updated (backup next to it)"
fi

for mp in $MOUNTS; do
  mnt=$(systemd-escape -p --suffix=mount "$mp"); auto=${mnt%.mount}.automount
  if systemctl is-active -q "$auto"; then echo "$mp: automount already active"; continue; fi
  if systemctl stop "$mnt"; then
    # Docker made this empty folder while the share was down (2026-12-16).
    if [ "$mp" = /mnt/mimir-backups ] && ! mountpoint -q "$mp"; then rmdir "$mp/minecraft" 2>/dev/null || true; fi
    systemctl start "$auto" || { echo "$mp: automount failed, mounting the old way" >&2; systemctl start "$mnt"; }
  else
    echo "$mp: in use, left mounted; the automount takes over at next boot" >&2
  fi
  ls "$mp/" >/dev/null   # first use: triggers the mount
  findmnt -n -t nfs,nfs4 -T "$mp/" >/dev/null && echo "$mp: NFS mounted" || echo "$mp: NOT mounted" >&2
done
