#!/usr/bin/env bash
# Exercises the fstab rewrite in scripts/nas_automount.sh (--print, no root):
# both NAS NFS lines gain the automount options, every other line is kept
# byte for byte, a commented-out NAS line is left alone, and a second pass
# changes nothing.
# Run from anywhere: scripts/tests/test_nas_automount.sh
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
script="$here/../nas_automount.sh"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
cat > "$work/fstab" <<'EOT'
# /etc/fstab: static file system information.
UUID=28745ba9-078a-4252-af7f-6b5b7024e3e2 /               ext4    errors=remount-ro 0       1
UUID=c9e83c5b-df0e-4739-a1c1-fa648ec2894e  /mnt/timemachine     ext4  defaults,nofail  0 2
#10.0.10.40:/volume1/pve-backups  /mnt/mimir-backups  nfs  vers=3,nofail  0 0
10.0.10.40:/volume1/pve-backups         /mnt/mimir-backups   nfs   vers=3,nofail     0 0
10.0.10.40:/volume1/retrogames  /mnt/mimir-retrogames  nfs  vers=3,ro,nofail  0 0
EOT
FSTAB="$work/fstab" "$script" --print > "$work/once"
FSTAB="$work/once" "$script" --print > "$work/twice"
A=_netdev,x-systemd.automount,x-systemd.mount-timeout=30s
check "backups line gains the options" "grep -qx '10.0.10.40:/volume1/pve-backups /mnt/mimir-backups nfs vers=3,nofail,$A 0 0' '$work/once'"
check "retrogames line gains the options" "grep -qx '10.0.10.40:/volume1/retrogames /mnt/mimir-retrogames nfs vers=3,ro,nofail,$A 0 0' '$work/once'"
check "other lines unchanged" "diff <(head -4 '$work/fstab') <(head -4 '$work/once') >/dev/null"
check "commented line untouched" "grep -qx '#10.0.10.40:/volume1/pve-backups  /mnt/mimir-backups  nfs  vers=3,nofail  0 0' '$work/once'"
check "second pass changes nothing" "cmp -s '$work/once' '$work/twice'"
check "line count kept" "[ \$(wc -l < '$work/fstab') = \$(wc -l < '$work/once') ]"
exit $fail
