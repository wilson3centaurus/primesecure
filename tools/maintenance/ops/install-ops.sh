#!/bin/bash
# RoboKorda Ops installer (idempotent). Run as root on the VPS from a folder containing these files.
# Prereqs installed separately: tailscale (tailscale up --accept-dns=false), cockpit (no network-manager).
set -euo pipefail
cd "$(dirname "$0")"
sed -i 's/\r$//' ./*
install -d -m 755 /var/log/robokorda-ops /var/lib/robokorda-ops /var/www/robokorda-ops
install -m 750 robokorda-weekly-upgrade.sh robokorda-scheduled-reboot.sh /usr/local/sbin/
install -m 750 robokorda-ops-status.py /usr/local/sbin/
install -m 644 robokorda-weekly-upgrade.service robokorda-weekly-upgrade.timer \
  robokorda-scheduled-reboot.service robokorda-scheduled-reboot.timer \
  robokorda-ops-status.service robokorda-ops-status.timer /etc/systemd/system/
install -m 644 index.html /var/www/robokorda-ops/index.html
install -m 644 nginx-robokorda-ops.conf /etc/nginx/sites-available/robokorda-ops
ln -sf /etc/nginx/sites-available/robokorda-ops /etc/nginx/sites-enabled/robokorda-ops
# Cockpit: plain http is acceptable because 9090 is only reachable on tailscale0 (WireGuard-encrypted)
install -d /etc/cockpit
cat > /etc/cockpit/cockpit.conf <<'CONF'
[WebService]
AllowUnencrypted = true
LoginTitle = RoboKorda Ops
CONF
# Firewall: Ops page + Cockpit only on the tailnet
ufw allow in on tailscale0 to any port 9090 proto tcp comment 'Cockpit (tailnet only)' >/dev/null
ufw allow in on tailscale0 to any port 8088 proto tcp comment 'RoboKorda Ops page (tailnet only)' >/dev/null
cat > /etc/logrotate.d/robokorda-ops <<'CONF'
/var/log/robokorda-ops/*.log {
  monthly
  rotate 12
  compress
  missingok
  notifempty
}
CONF
nginx -t
systemctl reload nginx
systemctl restart cockpit.socket
systemctl daemon-reload
systemctl enable --now robokorda-ops-status.timer robokorda-weekly-upgrade.timer robokorda-scheduled-reboot.timer
systemctl start robokorda-ops-status.service
echo "installed"
