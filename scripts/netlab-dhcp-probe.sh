#!/usr/bin/env bash
# Active DHCP probe → node_exporter textfile collector.
# Sends a DHCP discover to edge-router (192.168.99.1) and records success.
# Run by a systemd.timer on mgmt (see hosts/mgmt/default.nix); needs root
# for the raw socket dhcping uses. Writes atomically so the collector never
# reads a half-written file.
set -euo pipefail

dir=/var/lib/node_exporter/textfile_collector
file="$dir/dhcp_probe.prom"
mkdir -p "$dir"

if dhcping -s 192.168.99.1 -c 192.168.99.10 -t 5 >/dev/null 2>&1; then
  echo 'dhcp_probe_success 1' > "$file.tmp"
else
  echo 'dhcp_probe_success 0' > "$file.tmp"
fi
mv "$file.tmp" "$file"
