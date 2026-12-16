#!/bin/sh
# Runs standby-aware-smart-check.sh on the NAS itself, outside this container: once at start, then again every CHECK_EVERY seconds in case
# something has undone it. LOG_LEVEL is normal (everything: each look, what it found, what it did), quiet (the startup line only) or
# silent (nothing). Times are UTC.
level="${LOG_LEVEL:-normal}"
delay="${START_DELAY:-300}"
every="${CHECK_EVERY:-14400}"

stamp() { while IFS= read -r line; do echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) $line"; done; }
look() { nsenter -t 1 -m -u -i -n -- env START_DELAY="$delay" sh -c "$(cat /usr/local/share/standby-aware-smart-check.sh)" 2>&1; }

# stopping this undoes nothing, which is worth saying where someone will look
stop() {
    [ "$level" != normal ] || echo "stopping; if the change is in place it stays until the NAS restarts" | stamp
    # shellcheck disable=SC2046 # one pid per word is what kill wants
    kill $(jobs -p) 2>/dev/null
    exit 0
}

trap stop TERM INT

case "$level" in
    normal | quiet | silent) ;;
    *) echo "LOG_LEVEL $level is not normal, quiet or silent, using normal" | stamp; level=normal ;;
esac

[ "$level" = silent ] || echo "standby-aware-smart-check ${STANDBY_AWARE_VERSION:-dev} (${STANDBY_AWARE_COMMIT:-unknown}) started: log level $level, first look in $delay s, then every $every s" | stamp

# each step runs in the background and is waited for, so a stop is heard at once and not after the wait or the sleep
while true; do
    if [ "$level" = normal ]; then
        look | stamp &
    else
        look > /dev/null &
    fi
    wait $!

    delay=0
    sleep "$every" &
    wait $!
done
