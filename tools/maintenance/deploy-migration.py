"""Inspect (default) or apply (--apply) one reviewed primesecure migration on the school server.

Uploads the migration + deploy-migration-server.sh with SHA256SUMS to a new mode-0700 directory;
the server script re-checks the checksums and identity, refuses if the objects already exist, backs
up the primesecure schema, trial-runs in a rolled-back transaction, applies under an advisory lock,
verifies RLS/grants/PostgREST and writes a private receipt. Prints no secrets or student data.
Usage: deploy-migration.py MIGRATION.sql --tables "t1 t2" --functions "f1 f2" [--apply]
"""
import argparse, hashlib, shlex
from datetime import datetime, timezone
from pathlib import Path
import paramiko

REPO = Path(__file__).resolve().parents[2]
HOST = "178.238.227.229"

def run(c, cmd):
    _, o, e = c.exec_command(cmd); out, err = o.read().decode(), e.read().decode()
    if o.channel.recv_exit_status(): raise SystemExit(f"Remote command failed:\n{err[-2000:]}{out[-500:]}")
    return out.strip()

def main():
    p = argparse.ArgumentParser(); p.add_argument("migration"); p.add_argument("--tables", required=True); p.add_argument("--functions", required=True)
    p.add_argument("--apply", action="store_true"); a = p.parse_args()
    files = {a.migration: REPO / "supabase/migrations" / a.migration, "deploy-migration-server.sh": REPO / "tools/maintenance/deploy-migration-server.sh"}
    digests = {n: hashlib.sha256(f.read_bytes()).hexdigest() for n, f in files.items()}
    print({n: d[:12] for n, d in digests.items()}, flush=True)
    c = paramiko.SSHClient(); c.load_system_host_keys(str(Path.home() / ".ssh/known_hosts")); c.set_missing_host_key_policy(paramiko.RejectPolicy())
    c.connect(HOST, username="root", key_filename=str(Path.home() / ".ssh/primesecure_support_ed25519"), timeout=15, allow_agent=False, look_for_keys=False)
    try:
        psql = "docker exec -i supabase-db psql -X -A -t -U supabase_admin -d postgres -c "
        present = run(c, psql + shlex.quote("select string_agg(t, ',') from unnest(string_to_array(" + "'" + a.tables.replace("'", "") + "'" + ", ' ')) t where to_regclass('primesecure.'||t) is not null"))
        print("already present:", present or "none", flush=True)
        if not a.apply: print("Inspect only; pass --apply."); return
        remote = f"/root/primesecure-deployments/{a.migration.removesuffix('.sql')}-{datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')}"
        run(c, f"install -d -m 700 {shlex.quote(remote)}")
        with c.open_sftp() as s:
            for n, f in files.items():
                s.put(str(f), f"{remote}/{n}"); s.chmod(f"{remote}/{n}", 0o700 if n.endswith(".sh") else 0o600)
            with s.open(f"{remote}/SHA256SUMS", "w") as m:
                for n, d in digests.items(): m.write(f"{d}  {n}\n")
        print(run(c, f"cd {shlex.quote(remote)} && ./deploy-migration-server.sh {shlex.quote(a.migration)} {shlex.quote(a.tables)} {shlex.quote(a.functions)} 2>&1"))
    finally:
        c.close()

if __name__ == "__main__": main()
