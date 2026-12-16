"""Publish a fleet-signed agent APK as an active release (what the dashboard's Agent updates form does).

Uploads the APK to the private 'agent' bucket via the server's own Storage API with the service key
(read on the server, never printed), inserts public.agent_releases, then downloads it back and checks
the SHA-256. Refuses if the version code already exists.
Usage: publish-agent-release.py APK --code N --name NAME [--notes TEXT] [--paused]
"""
import argparse, hashlib, shlex, uuid
from pathlib import Path
import paramiko

HOST, API = "178.238.227.229", "https://api.robokorda.duckdns.org"
PSQL = "docker exec -i supabase-db psql -X -q -A -t -v ON_ERROR_STOP=1 -U supabase_admin -d postgres"
KEY = "$(sed -n 's/^SERVICE_ROLE_KEY=//p' /root/supabase/docker/.env | tail -n1 | tr -d '\r' | sed 's/^\"//;s/\"$//')"

def run(c, cmd):
    _, o, e = c.exec_command(cmd); out, err = o.read().decode(), e.read().decode()
    if o.channel.recv_exit_status(): raise SystemExit(f"Remote command failed: {err[-800:]}{out[-300:]}")
    return out.strip()

def main():
    p = argparse.ArgumentParser(); p.add_argument("apk", type=Path); p.add_argument("--code", type=int, required=True)
    p.add_argument("--name", required=True); p.add_argument("--notes", default=""); p.add_argument("--paused", action="store_true")
    a = p.parse_args(); data = a.apk.read_bytes(); sha = hashlib.sha256(data).hexdigest()
    path = f"releases/{a.code}-{uuid.uuid4()}.apk"
    c = paramiko.SSHClient(); c.load_system_host_keys(str(Path.home() / ".ssh/known_hosts")); c.set_missing_host_key_policy(paramiko.RejectPolicy())
    c.connect(HOST, username="root", key_filename=str(Path.home() / ".ssh/primesecure_support_ed25519"), timeout=15, allow_agent=False, look_for_keys=False)
    try:
        if run(c, f"{PSQL} -c {shlex.quote(f'select count(*) from public.agent_releases where version_code={a.code}')}") != "0":
            raise SystemExit(f"Version code {a.code} is already published.")
        staged = f"/root/primesecure-deployments/agent-{a.code}.apk"
        run(c, "install -d -m 700 /root/primesecure-deployments")
        with c.open_sftp() as s:
            with s.open(staged, "wb") as h: h.write(data)
        if run(c, f"sha256sum {staged} | cut -d' ' -f1") != sha: raise SystemExit("Upload hash mismatch.")
        code = run(c, f"K={KEY}; curl -sS -o /dev/null -w '%{{http_code}}' -X POST {API}/storage/v1/object/agent/{path} -H \"apikey: $K\" -H \"Authorization: Bearer $K\" "
                      f"-H 'content-type: application/vnd.android.package-archive' --data-binary @{staged}")
        if code != "200": raise SystemExit(f"Storage upload returned HTTP {code}.")
        back = run(c, f"K={KEY}; curl -sS {API}/storage/v1/object/agent/{path} -H \"apikey: $K\" -H \"Authorization: Bearer $K\" | sha256sum | cut -d' ' -f1")
        if back != sha: raise SystemExit("Stored object hash mismatch; release row not created.")
        q = ("insert into public.agent_releases(version_code,version_name,storage_path,sha256,notes,active) values "
             f"({a.code},{lit(a.name)},{lit(path)},{lit(sha)},{lit(a.notes) if a.notes else 'null'},{'false' if a.paused else 'true'}) returning version_code||' '||active")
        print("release:", run(c, f"{PSQL} -c {shlex.quote(q)}"), "path:", path, "sha256:", sha[:12])
        run(c, f"rm -f {staged}")
    finally:
        c.close()

def lit(s): return "'" + s.replace("'", "''") + "'"

if __name__ == "__main__": main()
