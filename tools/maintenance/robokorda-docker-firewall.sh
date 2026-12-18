#!/bin/bash
# RoboKorda Ops: keep Docker-published admin/database ports off the public internet.
# Docker's published ports bypass UFW, so we filter them in DOCKER-USER.
# Only NEW connections arriving on the public interface are dropped; Tailscale
# (tailscale0), localhost and nginx -> 127.0.0.1 paths are unaffected.
# Installed at /usr/local/sbin, run by robokorda-docker-firewall.service.
set -euo pipefail
PUBLIC_IF="${PUBLIC_IF:-eth0}"
# 5432/6543 Supabase pooler, 8000/8443 Kong (Studio/API direct), 9000 Portainer, 3001 Uptime Kuma
PORTS="${PORTS:-5432 6543 8000 8443 9000 3001}"
CHAIN=ROBOKORDA-DOCKER
for ipt in iptables ip6tables; do
  command -v "$ipt" >/dev/null || continue
  "$ipt" -nL DOCKER-USER >/dev/null 2>&1 || "$ipt" -N DOCKER-USER
  "$ipt" -nL "$CHAIN" >/dev/null 2>&1 || "$ipt" -N "$CHAIN"
  "$ipt" -F "$CHAIN"
  for p in $PORTS; do
    "$ipt" -A "$CHAIN" -i "$PUBLIC_IF" -p tcp -m conntrack --ctstate NEW --ctorigdstport "$p" --ctdir ORIGINAL -j DROP
  done
  "$ipt" -A "$CHAIN" -j RETURN
  "$ipt" -C DOCKER-USER -j "$CHAIN" 2>/dev/null || "$ipt" -I DOCKER-USER 1 -j "$CHAIN"
done
echo "robokorda-docker-firewall: blocked public $PUBLIC_IF -> ${PORTS}"
