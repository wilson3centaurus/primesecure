#!/bin/bash
# RoboKorda Ops: weekly package upgrade (security updates also run daily via unattended-upgrades).
# Uses "upgrade", not "dist-upgrade": never removes packages or jumps releases. Keeps existing config files.
set -uo pipefail
STATE=/var/lib/robokorda-ops; mkdir -p "$STATE"
export DEBIAN_FRONTEND=noninteractive
start=$(date -Is)
echo "== $start weekly upgrade start"
apt-get -o DPkg::Lock::Timeout=900 update -qq
before=$(apt list --upgradable 2>/dev/null | grep -c upgradable || true)
apt-get -o DPkg::Lock::Timeout=900 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -y upgrade
rc=$?
after=$(apt list --upgradable 2>/dev/null | grep -c upgradable || true)
reboot=false; [ -f /var/run/reboot-required ] && reboot=true
printf '{"started":"%s","finished":"%s","exit":%d,"upgradable_before":%d,"held_back_after":%d,"reboot_required":%s}\n' \
  "$start" "$(date -Is)" "$rc" "$before" "$after" "$reboot" > "$STATE/last-upgrade.json"
echo "== $(date -Is) weekly upgrade done rc=$rc upgraded~$((before-after)) reboot_required=$reboot"
exit $rc
