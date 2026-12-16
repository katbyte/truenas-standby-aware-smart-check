#!/bin/sh
# Runs standby-aware-smart-check.sh on the NAS itself, outside this container, then idles so the app shows as running.
nsenter -t 1 -m -u -i -n -- env START_DELAY="${START_DELAY:-300}" sh -c "$(cat /usr/local/share/standby-aware-smart-check.sh)"

exec tail -f /dev/null
