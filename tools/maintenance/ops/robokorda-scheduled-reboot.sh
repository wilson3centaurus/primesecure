#!/bin/bash
# RoboKorda Ops: fortnightly maintenance reboot. All services on this box are enabled/restart=always
# (verified 2026-12-17). Never reboots during the DB backup, and never twice within 3 days.
set -uo pipefail
STATE=/var/lib/robokorda-ops; mkdir -p "$STATE"
up=$(awk '{print int($1)}' /proc/uptime)
if [ "$up" -lt 259200 ]; then echo "$(date -Is) skip: uptime ${up}s < 3 days"; exit 0; fi
echo "$(date -Is) waiting for DB backup lock"
exec 9>/run/primesecure-db-backup.lock
flock -w 3600 9 || { echo "$(date -Is) skip: backup still running after 1h"; exit 0; }
date -Is > "$STATE/last-scheduled-reboot"
echo "$(date -Is) rebooting (uptime ${up}s)"
sync
systemctl reboot
