#!/usr/bin/env bash
# Runs the image against TrueNAS's real disk check, one release at a time, inside a stand-in NAS: a container that holds that release's file
# where TrueNAS keeps it. The files are fetched from iX's repository and kept in tests/.cache.
# Usage: tests/run.sh <image> [ref ...]   with no refs, every release in tests/versions; a ref given by hand is expected to apply
set -uo pipefail

image=${1:?usage: tests/run.sh <image> [ref ...]}
shift

here=$(cd "$(dirname "$0")" && pwd)
cache=${CACHE_DIR:-$here/.cache}
nas=standby-aware-smart-check-test-nas
nas_image=${NAS_IMAGE:-mirror.gcr.io/library/python:3-slim}
raw=https://raw.githubusercontent.com/truenas/middleware
dir=/usr/lib/python3/dist-packages/middlewared/utils/disks_
file=$dir/disk_class.py
before='cmd = ["smartctl", "-x", self.devpath]'
after='cmd = ["smartctl", "-n", "standby", "-x", self.devpath]'
failed=0

ok() { echo "  ok    $1"; }
fail() { echo "  FAIL  $1"; failed=1; }
check() { if "${@:2}" >/dev/null 2>&1; then ok "$1"; else fail "$1"; fi; }

# fetch <ref> <path in iX's repository> <name>: saves the file under the cache, or leaves nothing when that release has no such file
fetch() {
    local out="$cache/${1//\//_}/$3" code
    [ -e "$out" ] || [ -e "$out.absent" ] && return 0

    mkdir -p "$(dirname "$out")"
    code=$(curl -sL --retry 3 --max-time 30 -o "$out.part" -w '%{http_code}' "$raw/$1/src/middlewared/middlewared/$2")

    case "$code" in
        200) mv "$out.part" "$out" ;;
        404) rm -f "$out.part"; touch "$out.absent" ;;
        *) rm -f "$out.part"; echo "could not fetch $2 at $1 (HTTP $code)"; exit 2 ;;
    esac
}

# puts the stand-in NAS back to a fresh start, holding the given file as its disk check (or none)
reset_nas() {
    docker exec "$nas" sh -c "umount $file 2>/dev/null; rm -rf $dir /run/standby-aware-smart-check /var/log/systemctl.log; mkdir -p $dir"
    [ -z "${1:-}" ] || docker cp -q "$1" "$nas:$file"
}

# runs the image the way the compose file does, against the stand-in NAS, and prints what it logged once it has said what it did
run_image() {
    local id logs
    id=$(docker run -d --privileged --pid "container:$nas" -e START_DELAY=0 "$image")

    for _ in $(seq 60); do
        logs=$(docker logs "$id" 2>&1)
        grep -q 'applied' <<<"$logs" && break
        sleep 0.5
    done

    docker rm -f "$id" >/dev/null
    echo "$logs"
}

restarts() { docker exec "$nas" sh -c 'cat /var/log/systemctl.log 2>/dev/null' | grep -c '^restart middlewared$'; }
# shellcheck disable=SC2329 # called through check
mounted() { docker exec "$nas" mountpoint -q "$file"; }

test_applied() {
    local ref=$1 src="$cache/${1//\//_}" logs

    reset_nas "$src/disk_class.py"
    logs=$(run_image)

    check "says applied" grep -qx 'applied' <<<"$logs"
    check "the edited copy is over TrueNAS's file" mounted
    check "only the smartctl line differs" diff <(printf -- '-%s\n+%s\n' "$before" "$after") <(diff -u "$src/disk_class.py" <(docker exec "$nas" cat "$file") | grep '^[-+] ' | sed -E 's/^([-+]) +/\1/')
    check "the middleware was restarted once" test "$(restarts)" = 1
    check "a sleeping disk is asked with -n standby and raises nothing" docker exec "$nas" python3 /behaviour.py "$file"
    check "TrueNAS's check still treats a failed read as no alert" grep -q 'smartctl_info(return_json=True, raise_alert=False)' "$src/smart.py"

    logs=$(run_image)
    check "a second start says already applied" grep -qx 'already applied' <<<"$logs"
    check "a second start does not restart the middleware" test "$(restarts)" = 1
}

test_absent() {
    local logs

    reset_nas
    logs=$(run_image)

    check "says the check is not there" grep -q 'is not where it was, not applied' <<<"$logs"
    check "the middleware was not restarted" test "$(restarts)" = 0
}

# an update that changed the line, or left a file that is not valid Python, must leave TrueNAS alone
test_refused() {
    local name=$1 changed=$2 logs

    reset_nas "$changed"
    logs=$(run_image)

    check "$name: says not applied" grep -q "line has changed, not applied" <<<"$logs"
    check "$name: TrueNAS's file is left alone" bash -c "! docker exec $nas mountpoint -q $file"
    check "$name: the middleware was not restarted" test "$(restarts)" = 0
}

cleanup() { docker rm -f "$nas" >/dev/null 2>&1; }
trap cleanup EXIT

cleanup
docker run -d --name "$nas" --privileged "$nas_image" sleep infinity >/dev/null || exit 2
docker exec "$nas" sh -c 'printf "#!/bin/sh\necho \"\$*\" >> /var/log/systemctl.log\n" > /usr/local/bin/systemctl; chmod +x /usr/local/bin/systemctl'
docker cp -q "$here/behaviour.py" "$nas:/behaviour.py"

if [ $# -gt 0 ]; then
    cases=$(printf '%s applied\n' "$@")
else
    cases=$(grep -v '^#' "$here/versions")
fi

last=
while read -r ref expect; do
    [ -n "$ref" ] || continue
    echo "$ref ($expect)"
    [ "$expect" != unsupported ] || continue

    fetch "$ref" utils/disks_/disk_class.py disk_class.py
    fetch "$ref" alert/source/smart.py smart.py
    have=absent
    [ -e "$cache/${ref//\//_}/disk_class.py" ] && have=applied

    if [ "$have" != "$expect" ]; then
        fail "expected the disk check to be $expect in this release"
        continue
    fi

    if [ "$expect" = applied ]; then
        test_applied "$ref"
        last="$cache/${ref//\//_}/disk_class.py"
    else
        test_absent
    fi
done <<<"$cases"

if [ -n "$last" ]; then
    echo "an update that changes things"
    tmp=$(mktemp -d)

    sed 's|"smartctl", "-x"|"smartctl", "--xall"|' "$last" > "$tmp/changed.py"
    test_refused "a changed line" "$tmp/changed.py"

    { cat "$last"; echo 'def broken(:'; } > "$tmp/broken.py"
    test_refused "a file that is not valid Python" "$tmp/broken.py"

    rm -rf "$tmp"
fi

[ "$failed" = 0 ] && echo "all passed" || echo "FAILED"
exit "$failed"
