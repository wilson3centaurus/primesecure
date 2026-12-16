"""Inspect (default) or deploy (--apply) supabase/functions/device-setup to the school server.

Refuses unless the live function is byte-identical to the given base revision (default origin/main),
so it never overwrites an unreviewed hot-fix. Backs up the live folder, installs the new index.ts,
restarts Edge Functions and health-checks; on a failed check it restores the backup and restarts again.
Prints no secrets.
"""
import argparse, hashlib, shlex, subprocess, uuid
from datetime import datetime, timezone
from pathlib import Path
import paramiko

REPO = Path(__file__).resolve().parents[2]
HOST = "178.238.227.229"
SOURCE = "supabase/functions/device-setup/index.ts"
EDGE = "supabase-edge-functions"
API_URL = "https://api.robokorda.duckdns.org"

def run(client, command, check=True):
    _, out, err = client.exec_command(command)
    text, error = out.read().decode(), err.read().decode()
    status = out.channel.recv_exit_status()
    if check and status: raise RuntimeError(f"Remote command failed ({status}): {error[-1500:]}{text[-500:]}")
    return status, text.strip()

def health(client, root):
    # Same probe as deploy-v28-server.sh, plus list_schools, which reads primesecure.system_schools.
    env_file = f"$(dirname $(dirname {shlex.quote(root)}))/.env"
    key = f"$(sed -n 's/^ANON_KEY=//p' {env_file} | tail -n 1 | tr -d '\r' | sed 's/^\"//;s/\"$//')"
    probe = lambda body: (f"K={key}; curl -sS --retry 8 --retry-delay 2 --retry-all-errors -w ' HTTP%{{http_code}}' -X POST {API_URL}/functions/v1/device-setup "
                          f"-H \"apikey: $K\" -H \"Authorization: Bearer $K\" -H 'content-type: application/json' --data {shlex.quote(body)}")
    _, bad = run(client, probe('{"action":"status","request_secret":"invalid"}'), check=False)
    _, schools = run(client, probe('{"action":"list_schools","request_secret":"%s"}' % uuid.uuid4()), check=False)
    ok = bad.endswith("HTTP401") and "invalid_request_secret" in bad and schools.endswith("HTTP200") and '"schools"' in schools
    return ok, bad[-60:], schools.count('"id"')

def main():
    parser = argparse.ArgumentParser(); parser.add_argument("--apply", action="store_true"); parser.add_argument("--base", default="origin/main")
    args = parser.parse_args()
    new = (REPO / SOURCE).read_bytes()
    base = subprocess.run(["git", "-C", str(REPO), "show", f"{args.base}:{SOURCE}"], capture_output=True, check=True).stdout
    new_sha, base_sha = hashlib.sha256(new).hexdigest(), hashlib.sha256(base).hexdigest()
    client = paramiko.SSHClient(); client.load_system_host_keys(str(Path.home() / ".ssh/known_hosts"))
    client.set_missing_host_key_policy(paramiko.RejectPolicy())
    client.connect(HOST, username="root", key_filename=str(Path.home() / ".ssh/primesecure_support_ed25519"), timeout=15, allow_agent=False, look_for_keys=False)
    try:
        _, root = run(client, f"docker inspect -f '{{{{range .Mounts}}}}{{{{if eq .Destination \"/home/deno/functions\"}}}}{{{{.Source}}}}{{{{end}}}}{{{{end}}}}' {EDGE}")
        live = f"{root}/device-setup/index.ts"
        _, live_sha = run(client, f"sha256sum {shlex.quote(live)} | cut -d' ' -f1")
        print(f"live={live_sha[:12]} base({args.base})={base_sha[:12]} new={new_sha[:12]}", flush=True)
        if live_sha == new_sha: print("Already deployed."); return
        if live_sha != base_sha: raise SystemExit("Live function differs from the base revision; refusing to overwrite it.")
        if not args.apply: print("Inspect only; pass --apply to deploy."); return
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
        backup, staged = f"/root/primesecure-backups/device-setup-{stamp}", f"/root/primesecure-deployments/device-setup-{stamp}.ts"
        run(client, f"install -d -m 700 {backup} /root/primesecure-deployments && cp -a {shlex.quote(root)}/device-setup {backup}/device-setup")
        with client.open_sftp() as sftp:
            with sftp.open(staged, "wb") as handle: handle.write(new)
            sftp.chmod(staged, 0o600)
        _, staged_sha = run(client, f"sha256sum {staged} | cut -d' ' -f1")
        if staged_sha != new_sha: raise SystemExit("Upload hash mismatch; nothing installed.")
        run(client, f"install -m 644 {staged} {shlex.quote(live)} && docker restart {EDGE} >/dev/null && sleep 4")
        ok, bad, schools = health(client, root)
        print(f"health: status-probe={bad!r} list_schools_ids={schools}", flush=True)
        if not ok:
            run(client, f"install -m 644 {backup}/device-setup/index.ts {shlex.quote(live)} && docker restart {EDGE} >/dev/null")
            raise SystemExit(f"Health check failed; restored the previous function from {backup}.")
        print(f"SUCCESS backup={backup}")
    finally:
        client.close()

if __name__ == "__main__": main()
