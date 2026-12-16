#!/bin/sh
# Makes TrueNAS's 90-minute disk check skip a sleeping disk, until the next restart. Runs on the NAS itself, as root.
# The edit is made fresh from TrueNAS's own file each time, so an update cannot leave a stale copy in place.
set -u

file=/usr/lib/python3/dist-packages/middlewared/utils/disks_/disk_class.py
copy=/run/standby-aware-smart-check/disk_class.py

if [ ! -f "$file" ]; then
    echo "TrueNAS's disk check is not where it was, not applied"
    exit 1
fi

if mountpoint -q "$file"; then
    echo "already applied"
    exit 0
fi

# the other apps get time to start before the middleware is restarted
sleep "${START_DELAY:-300}"

mkdir -p /run/standby-aware-smart-check
sed 's|cmd = \["smartctl", "-x", self.devpath\]|cmd = ["smartctl", "-n", "standby", "-x", self.devpath]|' "$file" > "$copy"
chmod 644 "$copy"

# exactly one line may differ, and the copy has to be valid Python
if [ "$(diff "$file" "$copy" | grep -c '^[<>]')" != 2 ] || ! python3 -m py_compile "$copy"; then
    echo "TrueNAS's line has changed, not applied"
    exit 1
fi

mount --bind "$copy" "$file" && systemctl restart middlewared && echo "applied"
