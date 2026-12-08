#!/bin/bash
# uninstall.sh - remove bootbridge: services, script, udev rule, configuration and saved key.
# Your files are NOT touched: the local folder, the folder on the partition, the Unison profile,
# backups and log stay where they are.
# Usage: sudo ./uninstall.sh
# SPDX-License-Identifier: MIT
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "Run it with sudo: sudo $0" >&2; exit 1; }

# shellcheck source=/dev/null
U=$( . /etc/bootbridge.conf 2>/dev/null; echo "${BB_USER:-}" )
systemctl disable --now bootbridge.timer 2>/dev/null
# Stopping the shutdown service runs its ExecStop: one last sync, so nothing is left behind.
if systemctl is-active -q bootbridge-shutdown.service; then
  echo "Running one last sync..."
  systemctl stop bootbridge-shutdown.service
fi
systemctl disable bootbridge-shutdown.service 2>/dev/null
rm -f /etc/systemd/system/bootbridge.service /etc/systemd/system/bootbridge.timer \
      /etc/systemd/system/bootbridge-shutdown.service /usr/local/sbin/bootbridge \
      /etc/udev/rules.d/99-bootbridge.rules /etc/bootbridge.conf
rm -rf /etc/bootbridge
systemctl daemon-reload
udevadm control --reload
echo "bootbridge removed."
if [ -n "$U" ]; then
  H=$(getent passwd "$U" | cut -d: -f6)
  echo "Left in place: the synced folders (with their .bootbridge-root marker files),"
  echo "  $H/.unison/bootbridge.prf and Unison's archive files in $H/.unison,"
  echo "  backups in $H/.local/share/bootbridge, log in $H/.local/state/bootbridge."
fi
