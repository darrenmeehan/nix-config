#!/usr/bin/env bash
# Opt-in dead-man's-switch WAN heartbeat.
# No-ops until an operator drops the target URL at /var/lib/secrets/heartbeat-url
# (a healthchecks.io-style https://…/ping URL). The systemd.timer fires on
# schedule; only once that file exists does it actually ping. Run by the
# netlab-wan-heartbeat.timer on mgmt.
set -euo pipefail

url_file=/var/lib/secrets/heartbeat-url
[ -s "$url_file" ] || exit 0

curl -fsS --max-time 10 "$(cat "$url_file")" >/dev/null
