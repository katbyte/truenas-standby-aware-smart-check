#!/usr/bin/env bash
# Runs the image against TrueNAS's real disk check, one release at a time, inside a stand-in NAS: a container that holds that release's file
# where TrueNAS keeps it. The files are fetched from iX's repository and kept in tests/.cache.
# Usage: tests/test-every-release.sh <image> [ref ...]   with no refs, every release in tests/releases.txt; a ref given by hand is expected to apply
set -uo pipefail

image=${1:?usage: tests/test-every-release.sh <image> [ref ...]}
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
    docker exec "$nas" sh -c "umount $file 2>/dev/null; rm -rf $dir /run/standby-aware-smart-check /var/log/systemctl.log /fail-restart; mkdir -p $dir"
    [ -z "${1:-}" ] || docker cp -q "$1" "$nas:$file"
}

# every look ends with one of these, after the time it was said
outcome=' (applied|already applied|nothing to do|not applied: .*)$'

# runs the image the way the compose file does, against the stand-in NAS, and prints what it logged once it has said what it did.
# its arguments are passed to docker run, such as -e LOG_LEVEL=quiet. WAIT_FOR=restart waits for the middleware's restart in place of
# the outcome line, for the levels that log no outcome
run_image() {
    local id logs
    id=$(docker run -d --privileged --pid "container:$nas" -e START_DELAY=0 "$@" "$image")

    for _ in $(seq 60); do
        logs=$(docker logs "$id" 2>&1)
        if [ "${WAIT_FOR:-outcome}" = restart ]; then [ "$(restarts)" = 1 ] && break; else grep -qE "$outcome" <<<"$logs" && break; fi
        sleep 0.5
    done

    sleep 0.5
    logs=$(docker logs "$id" 2>&1)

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

    check "says applied" grep -qE '^[^ ]+ applied$' <<<"$logs"
    check "the edited copy is over TrueNAS's file" mounted
    check "only the smartctl line differs" diff <(printf -- '-%s\n+%s\n' "$before" "$after") <(diff -u "$src/disk_class.py" <(docker exec "$nas" cat "$file") | grep '^[-+] ' | sed -E 's/^([-+]) +/\1/')
    check "the middleware was restarted once" test "$(restarts)" = 1
    check "a sleeping disk is asked with -n standby and raises nothing" docker exec "$nas" python3 /test-sleeping-disk.py "$file"
    check "TrueNAS's check still treats a failed read as no alert" grep -q 'smartctl_info(return_json=True, raise_alert=False)' "$src/smart.py"

    logs=$(run_image)
    check "a second start says already applied" grep -qE '^[^ ]+ already applied$' <<<"$logs"
    check "a second start does not restart the middleware" test "$(restarts)" = 1
}

test_absent() {
    local logs

    reset_nas
    logs=$(run_image)

    check "says the check is not there" grep -q ' not applied: this TrueNAS has no such check' <<<"$logs"
    check "the middleware was not restarted" test "$(restarts)" = 0
}

# while it runs it looks again, and puts the change back if something has taken it off
test_put_back() {
    local id

    reset_nas "$1"
    id=$(docker run -d --privileged --pid "container:$nas" -e START_DELAY=0 -e CHECK_EVERY=1 "$image")
    for _ in $(seq 40); do [ "$(restarts)" = 1 ] && break; sleep 0.5; done

    # the outcome is logged a moment after the restart, so wait for the line and not only for the restart
    docker exec "$nas" umount "$file"
    for _ in $(seq 40); do [ "$(docker logs "$id" 2>&1 | grep -cE '^[^ ]+ applied$')" = 2 ] && break; sleep 0.5; done

    check "put back: the edited copy is over TrueNAS's file again" mounted
    check "put back: the middleware was restarted for it, and only for it" test "$(restarts)" = 2
    check "put back: says applied both times" test "$(docker logs "$id" 2>&1 | grep -cE '^[^ ]+ applied$')" = 2
    check "put back: says the change had been taken off" grep -q ' found the change gone: it was in place at an earlier look' <<<"$(docker logs "$id" 2>&1)"

    local began=$SECONDS
    docker stop "$id" >/dev/null
    check "stop: is heard at once" test $((SECONDS - began)) -lt 5
    check "stop: says the change stays in place" grep -q ' stopping; if the change is in place it stays until the NAS restarts$' <<<"$(docker logs "$id" 2>&1)"
    check "stop: leaves the change in place" mounted

    docker rm -f "$id" >/dev/null
}

# what is logged at each level: everything, the startup line only, or nothing. the change is made whatever the level
test_logging() {
    local logs

    reset_nas "$1"
    logs=$(run_image)
    check "normal: starts with its version and settings" grep -qE '^[^ ]+ standby-aware-smart-check [^ ]+ \([^ ]+\) started: log level normal, first look in 0 s, then every 14400 s$' <<<"$(head -1 <<<"$logs")"
    check "normal: says which TrueNAS it looks at" grep -q " looking at TrueNAS $2\$" <<<"$logs"
    check "normal: says what it found" grep -q " found TrueNAS's own check, which wakes sleeping disks\$" <<<"$logs"
    check "normal: says each thing it did" test "$(grep -cE ' (made a copy of|put the copy over|restarted) ' <<<"$logs")" = 3
    check "normal: records the line as it was" grep -qF "   was: $before" <<<"$logs"
    check "normal: records the line as it is now" grep -qF "   now: $after" <<<"$logs"
    check "normal: a first time is not called a put-back" bash -c "! grep -q 'found the change gone' <<<\"\$0\"" "$logs"
    check "normal: every line carries the time" bash -c "! grep -qvE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z ' <<<\"\$0\"" "$logs"

    logs=$(run_image)
    check "normal: a later look says what it found" grep -q ' found the change in place$' <<<"$logs"

    reset_nas "$1"
    logs=$(WAIT_FOR=restart run_image -e LOG_LEVEL=quiet)
    check "quiet: the change is still made" mounted
    check "quiet: only the startup line is logged" grep -qE '^[^ ]+ standby-aware-smart-check .* started: log level quiet' <<<"$logs"
    check "quiet: and nothing else" test "$(grep -c '' <<<"$logs")" = 1

    reset_nas "$1"
    logs=$(WAIT_FOR=restart run_image -e LOG_LEVEL=silent)
    check "silent: the change is still made" mounted
    check "silent: nothing is logged" test -z "$logs"

    reset_nas "$1"
    logs=$(run_image -e LOG_LEVEL=loud)
    check "an unknown level: says so and logs everything" grep -q ' LOG_LEVEL loud is not normal, quiet or silent, using normal$' <<<"$logs"
}

# a middleware that will not restart must not be left looking as if the change were in
test_restart_fails() {
    local logs

    reset_nas "$1"
    docker exec "$nas" touch /fail-restart
    logs=$(run_image)

    check "restart fails: says not applied" grep -q ' not applied: could not restart' <<<"$logs"
    check "restart fails: the copy is taken off again" bash -c "! docker exec $nas mountpoint -q $file"
}

# a TrueNAS that already asks with -n standby needs nothing done
test_native() {
    local logs

    reset_nas "$1"
    logs=$(run_image)

    check "already in TrueNAS: says nothing to do" grep -qE '^[^ ]+ nothing to do$' <<<"$logs"
    check "already in TrueNAS: TrueNAS's file is left alone" bash -c "! docker exec $nas mountpoint -q $file"
    check "already in TrueNAS: the middleware was not restarted" test "$(restarts)" = 0
}

# an update that changed the line, or left a file that is not valid Python, must leave TrueNAS alone, and the log must show what was found
test_refused() {
    local name=$1 changed=$2 says=$3 shows=$4 logs

    reset_nas "$changed"
    logs=$(run_image)

    check "$name: says not applied" grep -q "$says" <<<"$logs"
    check "$name: shows what it found" grep -qE "$shows" <<<"$logs"
    check "$name: TrueNAS's file is left alone" bash -c "! docker exec $nas mountpoint -q $file"
    check "$name: the middleware was not restarted" test "$(restarts)" = 0
}

cleanup() { docker rm -f "$nas" >/dev/null 2>&1; }
trap cleanup EXIT

cleanup
docker run -d --name "$nas" --privileged "$nas_image" sleep infinity >/dev/null || exit 2
docker exec "$nas" sh -c 'printf "#!/bin/sh\n[ -e /fail-restart ] && exit 1\necho \"\$*\" >> /var/log/systemctl.log\n" > /usr/local/bin/systemctl; chmod +x /usr/local/bin/systemctl'
docker cp -q "$here/test-sleeping-disk.py" "$nas:/test-sleeping-disk.py"

if [ $# -gt 0 ]; then
    cases=$(printf '%s applied\n' "$@")
else
    cases=$(grep -v '^#' "$here/releases.txt")
fi

last=
last_version=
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

    docker exec "$nas" sh -c "echo '${ref#TS-}' > /etc/version"

    if [ "$expect" = applied ]; then
        test_applied "$ref"
        last="$cache/${ref//\//_}/disk_class.py"
        last_version=${ref#TS-}
    else
        test_absent
    fi
done <<<"$cases"

if [ -n "$last" ]; then
    echo "an update that changes things"
    tmp=$(mktemp -d)

    sed 's|"smartctl", "-x"|"smartctl", "--xall"|' "$last" > "$tmp/changed.py"
    test_refused "a changed line" "$tmp/changed.py" " not applied: TrueNAS's line has changed" 'TrueNAS has at line [0-9]+: cmd = \["smartctl", "--xall", self.devpath\]'

    { cat "$last"; echo 'def broken(:'; } > "$tmp/broken.py"
    test_refused "a file that is not valid Python" "$tmp/broken.py" " not applied: the edited copy is not valid Python" 'SyntaxError'

    sed "s|$before|$after|" "$last" > "$tmp/native.py"
    test_native "$tmp/native.py"

    rm -rf "$tmp"

    echo "something takes the change off while it runs"
    test_put_back "$last"

    echo "the middleware will not restart"
    test_restart_fails "$last"

    echo "what is logged"
    test_logging "$last" "$last_version"
fi

[ "$failed" = 0 ] && echo "all passed" || echo "FAILED"
exit "$failed"
