"""Inspect (default) or deploy (--apply) the V28 setup-modes release to the school server.

Uploads a hash-pinned bundle (five primesecure migrations, device-setup function, server script)
to a new mode-0700 directory and runs deploy-v28-server.sh, which backs up, trial-runs the
migrations in a rolled-back transaction, applies them under an advisory lock, verifies RLS and
grants, installs the function, restarts Edge Functions and health-checks. Prints no secrets.
"""
import argparse, hashlib, json, shlex
from datetime import datetime, timezone
from pathlib import Path
import paramiko

REPO = Path(__file__).resolve().parents[2]
HOST = "178.238.227.229"
FILES = {"deploy-v28-server.sh": REPO / "tools/maintenance/deploy-v28-server.sh",
         "device-setup/index.ts": REPO / "supabase/functions/device-setup/index.ts"}
for name in ("20261210120000_setup_modes.sql", "20261211090000_device_runtime_modes.sql", "20261212090000_convert_private_device.sql",
             "20261213090000_password_vault.sql", "20261214090000_wifi_vouchers.sql"):
    FILES[name] = REPO / "supabase/migrations" / name
PSQL = "docker exec -i supabase-db psql -X -q -A -t -v ON_ERROR_STOP=1 -U supabase_admin -d postgres"

def run(client, command):
    _, out, err = client.exec_command(command)
    text, error = out.read().decode(), err.read().decode()
    if out.channel.recv_exit_status(): raise RuntimeError(f"Remote command failed: {error[-2500:]}{text[-500:]}")
    return text.strip()

def inspect(client):
    q = ("select json_build_object('school',(select name from public.schools where id='14eea188-73b1-40bc-8f8d-15afbea27ffa'),"
         "'v28_tables',(select count(*) from unnest(array['system_schools','setup_code_purposes','private_owners','device_profiles','enrolment_codes',"
         "'password_vault','password_reveals','offline_unlock_codes','wifi_vouchers']) t where to_regclass('primesecure.'||t) is not null),"
         "'schools',(select count(*) from public.schools))")
    return json.loads(run(client, f"{PSQL} -c {shlex.quote(q)}"))

def main():
    parser = argparse.ArgumentParser(); parser.add_argument("--apply", action="store_true"); args = parser.parse_args()
    digests = {name: hashlib.sha256(path.read_bytes()).hexdigest() for name, path in FILES.items()}
    client = paramiko.SSHClient(); client.load_system_host_keys(str(Path.home() / ".ssh/known_hosts"))
    client.set_missing_host_key_policy(paramiko.RejectPolicy())
    client.connect(HOST, username="root", key_filename=str(Path.home() / ".ssh/primesecure_support_ed25519"), timeout=15, allow_agent=False, look_for_keys=False)
    try:
        print(json.dumps({"before": inspect(client), "reviewed_sha256": digests}, indent=1), flush=True)
        if not args.apply: return
        remote = f"/root/primesecure-deployments/v28-setup-modes-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}"
        run(client, f"install -d -m 700 {shlex.quote(remote)} {shlex.quote(remote + '/device-setup')}")
        with client.open_sftp() as sftp:
            for name, path in FILES.items():
                sftp.put(str(path), f"{remote}/{name}"); sftp.chmod(f"{remote}/{name}", 0o700 if name.endswith(".sh") else 0o600)
            with sftp.open(f"{remote}/SHA256SUMS", "w") as manifest:
                for name, digest in digests.items(): manifest.write(f"{digest}  {name}\n")
        print(run(client, f"cd {shlex.quote(remote)} && ./deploy-v28-server.sh 2>&1"), flush=True)
        print(json.dumps({"after": inspect(client), "bundle": remote}, indent=1), flush=True)
    finally:
        client.close()

if __name__ == "__main__": main()
