#!/usr/bin/env python3
"""RoboKorda Ops: collect read-only server status into /var/www/robokorda-ops/status.json.

Runs as root from robokorda-ops-status.timer every 30 s. The web page only reads this JSON;
nothing on the web side can execute commands. Every section is best-effort so one failing
probe never blanks the page. Contains no secrets (no env vars, no keys, no passwords).
"""
import json, os, re, shutil, socket, subprocess, time
from datetime import datetime, timezone
from pathlib import Path

OUT = Path("/var/www/robokorda-ops/status.json")
STATE = Path("/var/lib/robokorda-ops")
HIST = STATE / "history.json"
BACKUP_ROOT = Path("/root/primesecure-db-backups")
BACKUP_LOG = Path("/var/log/primesecure-db-backup.log")


def sh(cmd, timeout=15):
    try:
        return subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=timeout).stdout.strip()
    except Exception:
        return ""


def section(fn):
    try:
        return fn()
    except Exception as exc:  # noqa: BLE001 - best effort
        return {"error": str(exc)[:200]}


def cpu_percent():
    def read():
        f = [int(x) for x in open("/proc/stat").readline().split()[1:]]
        idle = f[3] + f[4]
        return idle, sum(f)
    i1, t1 = read(); time.sleep(0.5); i2, t2 = read()
    return round(100 * (1 - (i2 - i1) / max(1, t2 - t1)), 1)


def system():
    mem = {}
    for line in open("/proc/meminfo"):
        k, v = line.split(":"); mem[k] = int(v.split()[0]) * 1024
    du = shutil.disk_usage("/")
    load = os.getloadavg()
    up = float(open("/proc/uptime").read().split()[0])
    os_name = sh(". /etc/os-release && echo $PRETTY_NAME")
    return {
        "hostname": socket.gethostname(), "os": os_name, "kernel": os.uname().release,
        "cores": os.cpu_count(), "cpu_percent": cpu_percent(),
        "load": [round(x, 2) for x in load], "uptime_s": int(up),
        "boot": sh("uptime -s"),
        "mem_total": mem["MemTotal"], "mem_used": mem["MemTotal"] - mem["MemAvailable"],
        "swap_total": mem.get("SwapTotal", 0), "swap_used": mem.get("SwapTotal", 0) - mem.get("SwapFree", 0),
        "disk_total": du.total, "disk_used": du.used, "disk_free": du.free,
        "docker_disk": sh("docker system df --format '{{.Type}}|{{.Size}}|{{.Reclaimable}}'").splitlines(),
        "timezone": sh("timedatectl show -p Timezone --value"),
    }


def containers():
    out = sh("docker ps -a --format '{{json .}}'")
    rows = []
    for line in out.splitlines():
        try:
            c = json.loads(line)
        except ValueError:
            continue
        name = c.get("Names", "")
        proj = c.get("Labels", "")
        m = re.search(r"com\.docker\.compose\.project=([^,]+)", proj)
        rows.append({
            "name": name, "image": c.get("Image", "")[:60], "state": c.get("State", ""),
            "status": c.get("Status", ""), "project": m.group(1) if m else "",
            "ports": ", ".join(sorted({p.split("->")[0].split(":")[-1] for p in c.get("Ports", "").split(", ") if "->" in p})),
        })
    stats = {}
    for line in sh("docker stats --no-stream --format '{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}'", timeout=25).splitlines():
        parts = line.split("|")
        if len(parts) == 3:
            stats[parts[0]] = {"cpu": parts[1], "mem": parts[2].split(" / ")[0]}
    for r in rows:
        r.update(stats.get(r["name"], {}))
    return sorted(rows, key=lambda r: (r["project"], r["name"]))


def pm2():
    raw = sh("PM2_HOME=/root/.pm2 pm2 jlist 2>/dev/null")
    try:
        data = json.loads(raw[raw.find("["):]) if "[" in raw else []
    except ValueError:
        return []
    return [{
        "name": p.get("name"), "status": p.get("pm2_env", {}).get("status"),
        "restarts": p.get("pm2_env", {}).get("restart_time", 0),
        "cpu": p.get("monit", {}).get("cpu"), "mem": p.get("monit", {}).get("memory"),
    } for p in data]


def services():
    names = ["nginx", "docker", "ssh.socket", "tailscaled", "cockpit.socket", "redis-server",
             "pm2-root", "stockmind", "idcore-backend", "unattended-upgrades",
             "robokorda-docker-firewall", "ufw", "cron"]
    res = []
    for n in names:
        res.append({"name": n, "active": sh(f"systemctl is-active {n}") or "unknown",
                    "enabled": sh(f"systemctl is-enabled {n} 2>/dev/null") or "unknown"})
    failed = [l.split()[0] for l in sh("systemctl --failed --no-legend --plain").splitlines() if l.strip()]
    return {"list": res, "failed": failed}


def schedules():
    rows = []
    for line in sh("systemctl list-timers --all --no-legend --plain --output=json 2>/dev/null").splitlines()[:1]:
        try:
            for t in json.loads(line):
                unit = t.get("unit", "")
                if not any(k in unit for k in ("robokorda", "apt-daily", "certbot", "logrotate", "fstrim", "e2scrub")):
                    continue
                nxt = t.get("next")
                last = t.get("last")
                rows.append({"unit": unit, "activates": t.get("activates", ""),
                             "next": datetime.fromtimestamp(nxt / 1e6, timezone.utc).isoformat() if nxt else None,
                             "last": datetime.fromtimestamp(last / 1e6, timezone.utc).isoformat() if last else None})
        except ValueError:
            pass
    rows.append({"unit": "cron: primesecure-db-backup", "activates": "pg_dump nightly 02:30 server time",
                 "next": None, "last": None})
    return rows


def backups():
    files = sorted(BACKUP_ROOT.rglob("*.dump"), key=lambda p: p.stat().st_mtime, reverse=True)
    last_line = ""
    if BACKUP_LOG.exists():
        lines = [l for l in BACKUP_LOG.read_text(errors="ignore").splitlines() if "backup ok" in l or "FAIL" in l or "error" in l.lower()]
        last_line = lines[-1][:300] if lines else ""
    newest = files[0] if files else None
    return {
        "count": len(files),
        "total_bytes": sum(p.stat().st_size for p in files),
        "newest": f"{newest.parent.parent.name}/{newest.parent.name}" if newest else None,
        "newest_bytes": newest.stat().st_size if newest else 0,
        "newest_age_h": round((time.time() - newest.stat().st_mtime) / 3600, 1) if newest else None,
        "last_log": last_line,
        "os_images": sh("du -sh /root/primeos-backups 2>/dev/null | cut -f1"),
    }


def updates():
    lst = sh("apt list --upgradable 2>/dev/null | grep upgradable", timeout=30).splitlines()
    sec = [l for l in lst if "-security" in l]
    last = {}
    p = STATE / "last-upgrade.json"
    if p.exists():
        try:
            last = json.loads(p.read_text())
        except ValueError:
            pass
    return {"pending": len(lst), "security": len(sec), "packages": [l.split("/")[0] for l in lst][:60],
            "reboot_required": os.path.exists("/var/run/reboot-required"),
            "reboot_pkgs": Path("/var/run/reboot-required.pkgs").read_text().split() if os.path.exists("/var/run/reboot-required.pkgs") else [],
            "last_weekly": last,
            "last_scheduled_reboot": (STATE / "last-scheduled-reboot").read_text().strip() if (STATE / "last-scheduled-reboot").exists() else None}


def security():
    failed_ssh = sh("journalctl -u ssh -u ssh.socket --since '-24h' --no-pager -q 2>/dev/null | grep -cE 'Failed password|Invalid user'") or "0"
    top = sh("journalctl -u ssh --since '-24h' --no-pager -q 2>/dev/null | grep -oP '(Failed password|Invalid user).* from \\K[0-9a-f.:]+' | sort | uniq -c | sort -rn | head -5")
    sshd = sh("sshd -T 2>/dev/null | grep -Ei '^(passwordauthentication|permitrootlogin) '")
    listening = sh("ss -ltnH | awk '{print $4}' | grep -vE '^(127\\.|\\[::1\\]|172\\.|100\\.)' | sed -E 's/.*://' | sort -un | tr '\\n' ' '")
    return {
        "ssh_failed_24h": int(failed_ssh) if failed_ssh.isdigit() else 0,
        "ssh_top_sources": [l.split() for l in top.splitlines()],
        "sshd": dict(l.split(None, 1) for l in sshd.splitlines() if " " in l),
        "ufw": sh("ufw status | head -1"),
        "docker_port_guard": sh("systemctl is-active robokorda-docker-firewall"),
        "guarded_ports": sh("iptables -S ROBOKORDA-DOCKER 2>/dev/null | grep -oP 'ctorigdstport \\K[0-9]+' | tr '\\n' ' '").split(),
        "listening_public": listening.split(),
        "fail2ban": sh("systemctl is-active fail2ban 2>/dev/null") or "not installed",
    }


def tailscale():
    try:
        st = json.loads(sh("tailscale status --json 2>/dev/null") or "{}")
    except ValueError:
        st = {}
    me = st.get("Self", {}) or {}
    peers = [{"name": p.get("HostName"), "os": p.get("OS"), "online": p.get("Online")} for p in (st.get("Peer") or {}).values()]
    return {"state": st.get("BackendState"), "ips": me.get("TailscaleIPs", []),
            "dns": (me.get("DNSName") or "").rstrip("."), "peers": peers}


def history(sysinfo):
    try:
        h = json.loads(HIST.read_text()) if HIST.exists() else []
    except ValueError:
        h = []
    if isinstance(sysinfo, dict) and "cpu_percent" in sysinfo:
        h.append([int(time.time()), sysinfo["cpu_percent"],
                  round(100 * sysinfo["mem_used"] / sysinfo["mem_total"], 1), sysinfo["load"][0]])
    h = h[-240:]  # 2 hours at 30 s
    STATE.mkdir(parents=True, exist_ok=True)
    HIST.write_text(json.dumps(h))
    return h


def main():
    sysinfo = section(system)
    data = {
        "generated": datetime.now(timezone.utc).isoformat(),
        "system": sysinfo,
        "history": section(lambda: history(sysinfo)),
        "containers": section(containers),
        "pm2": section(pm2),
        "services": section(services),
        "schedules": section(schedules),
        "backups": section(backups),
        "updates": section(updates),
        "security": section(security),
        "tailscale": section(tailscale),
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    tmp = OUT.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, separators=(",", ":")))
    os.chmod(tmp, 0o644)
    tmp.replace(OUT)


if __name__ == "__main__":
    main()
