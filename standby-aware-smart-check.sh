#!/bin/sh
# Makes TrueNAS's 90-minute disk check skip a sleeping disk, until the next restart. Runs on the NAS itself, as root.
# The edit is made fresh from TrueNAS's own file each time, so an update cannot leave a stale copy in place.
# It says what it looks at, what it finds and each thing it does; the last line is the outcome.
set -u

file=/usr/lib/python3/dist-packages/middlewared/utils/disks_/disk_class.py
copy=/run/standby-aware-smart-check/disk_class.py
# left behind once the change is in, and gone after a restart of the NAS: it tells a first time from a time something took the change off
applied=/run/standby-aware-smart-check/applied
delay="${START_DELAY:-300}"

echo "looking at TrueNAS $(cat /etc/version 2>/dev/null || echo "of an unknown version")"

if [ ! -f "$file" ]; then
    echo "found no disk check at $file"
    echo "not applied: this TrueNAS has no such check, or it has moved"
    exit 1
fi

if mountpoint -q "$file" && grep -q '"smartctl", "-n", "standby", "-x"' "$file"; then
    echo "found the change in place"
    echo "already applied"
    exit 0
fi

if ! mountpoint -q "$file" && grep -q '"smartctl", "-n", "standby"' "$file"; then
    echo "found that TrueNAS now skips a sleeping disk by itself"
    echo "nothing to do"
    exit 0
fi

if [ -e "$applied" ]; then
    echo "found the change gone: it was in place at an earlier look and something has taken it off"
else
    echo "found TrueNAS's own check, which wakes sleeping disks"
fi

# the other apps get time to start before the middleware is restarted
if [ "$delay" != 0 ]; then
    echo "waiting $delay s for the other apps to start"
    sleep "$delay"
fi

mkdir -p /run/standby-aware-smart-check
sed 's|cmd = \["smartctl", "-x", self.devpath\]|cmd = ["smartctl", "-n", "standby", "-x", self.devpath]|' "$file" > "$copy"
chmod 644 "$copy"

# exactly one line may differ. when it does not, what TrueNAS has there now is what the next version of this needs to match
if [ "$(diff "$file" "$copy" | grep -c '^[<>]')" != 2 ]; then
    grep -n '"smartctl"' "$file" | sed -E 's/^([0-9]+): */TrueNAS has at line \1: /'
    echo "not applied: TrueNAS's line has changed"
    exit 1
fi

if ! python3 -m py_compile "$copy"; then
    echo "not applied: the edited copy is not valid Python"
    exit 1
fi

echo "made a copy of TrueNAS's file with the one line changed"
diff "$file" "$copy" | sed -n -E 's/^< +/  was: /p; s/^> +/  now: /p'

if ! mount --bind "$copy" "$file"; then
    echo "not applied: could not put the copy over TrueNAS's file"
    exit 1
fi

echo "put the copy over TrueNAS's file"

# without the restart TrueNAS keeps running its old check, so the copy comes off again and the next look starts over
if ! systemctl restart middlewared; then
    umount "$file"
    echo "not applied: could not restart TrueNAS's middleware, took the copy off again"
    exit 1
fi

echo "restarted TrueNAS's middleware"
touch "$applied"
echo "applied"
