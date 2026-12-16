# Server Ops dashboard (RoboKorda Ops)

Everything you used to need SSH for is in the browser, privately, through Tailscale.
Nothing here is reachable from the public internet.

## How to open it

1. Install Tailscale on your laptop or phone (tailscale.com/download). Sign in with the same account
   that approved the VPS (`robokorda-vps`).
2. Open **http://robokorda-vps:8088**. This is the RoboKorda Ops page. If the short name doesn't
   resolve, use the VPS's 100.x Tailscale IP.
3. The page links to everything else:

| Tool | Address (tailnet only) | Use it for |
|---|---|---|
| Ops page | `:8088` | Live CPU/memory/disk, containers, pm2, services, schedules, backups, updates, security, alerts |
| Cockpit | `:9090` (login `rkadmin`) | Web terminal, apt update/upgrade, reboot/shutdown, services and timers, file browser and editor, logs, storage |
| Supabase Studio | `:8000` (Kong dashboard login) | Browse and edit schemas, tables, SQL editor, auth users |
| Portainer | `:9000` | Docker stacks, containers, volumes |
| Uptime Kuma | `:3001` | Uptime monitors and alerts |

On first login `rkadmin` is forced to set a new password. rkadmin can use `sudo`, and in Cockpit you
can "Turn on administrative access" for root actions. rkadmin **cannot** log in over SSH with a
password (`/etc/ssh/sshd_config.d/99-rkadmin-no-password.conf`).

## Automatic tasks

| Task | When (server time Europe/Berlin; Harare = +1h) | Unit |
|---|---|---|
| Security updates | daily (Ubuntu unattended-upgrades) | `apt-daily-upgrade.timer` |
| Full package upgrade (`apt upgrade`, keeps configs, never dist-upgrade) | Sundays 03:30 | `robokorda-weekly-upgrade.timer` |
| Maintenance reboot (skips if up < 3 days, waits for the DB backup lock) | 1st and 3rd Sunday 04:30 | `robokorda-scheduled-reboot.timer` |
| Database backup (pg_dump, 14 daily, 8 weekly) | nightly 02:30 | `/etc/cron.d/primesecure-db-backup` |
| Ops page status refresh | every 30 s | `robokorda-ops-status.timer` |

To change one, open Cockpit → Services → Timers, or edit `OnCalendar=` in `/etc/systemd/system/<unit>.timer`
and run `systemctl daemon-reload`. To pause one, run `systemctl disable --now <unit>.timer`.
Logs are in `/var/log/robokorda-ops/` and the last results in `/var/lib/robokorda-ops/`.

Every app on this box comes back after a reboot. This was verified on 2026-12-17: 21 containers are
`unless-stopped`/`always`; pm2-root, stockmind, idcore-backend, nginx and redis are enabled.

## Firewall

Docker-published ports skip UFW. `robokorda-docker-firewall.service` adds a `ROBOKORDA-DOCKER`
chain under `DOCKER-USER`. It drops **new** connections that arrive on `eth0` for 5432, 6543
(Supabase pooler), 8000, 8443 (Kong direct), 9000 (Portainer) and 3001 (Kuma). Traffic via nginx
(`api.robokorda.duckdns.org` → 127.0.0.1:8000), localhost and tailscale0 is unaffected.
UFW allows 9090 and 8088 only on `tailscale0`.

Still public by design: 22, 80, 443, 20080, and the TURN ports for Move and FamilyView.
6432 (luckstar gateway) is still public because it belongs to another project. Decide with its owner.

Undo: `systemctl disable --now robokorda-docker-firewall && iptables -D DOCKER-USER -j ROBOKORDA-DOCKER`.

## Reinstall from scratch

```bash
curl -fsSL https://tailscale.com/install.sh | sh && tailscale up --accept-dns=false --hostname=robokorda-vps
apt-get install -y --no-install-recommends -t noble-backports cockpit-ws cockpit-system cockpit-bridge \
  cockpit-storaged cockpit-packagekit cockpit-files        # no-install-recommends avoids network-manager
install -m 750 tools/maintenance/robokorda-docker-firewall.sh /usr/local/sbin/
install -m 644 tools/maintenance/robokorda-docker-firewall.service /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now robokorda-docker-firewall
bash tools/maintenance/ops/install-ops.sh                  # timers, status collector, Ops page, UFW rules
```

## Open recommendations

- SSH for root still allows passwords (`50-cloud-init.conf`). Recommended: `PasswordAuthentication no`,
  `PermitRootLogin prohibit-password`, plus fail2ban. Do this once Tailscale and Cockpit access are confirmed.
- `ufic-cit-api` (pm2, not ours) is crash-looping (Prisma P1001, >13,000 restarts) and burning CPU.
- Rotate any API keys that were visible in the Contabo panel if anyone else has seen them.
