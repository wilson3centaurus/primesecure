"""Add an APK to the shared app library and make it a default install for chosen schools only.

Same records the dashboard's Apps library writes: the file goes to the private 'primesecure-hub'
bucket under shared/, a hub_items row (school_id null), hub_access for each school, and
hub_app_defaults(preinstall=true) so PrimeSecure installs it automatically there. Uploads use the
server's service key, read on the server and never printed. Refuses if the package is already in
the library. Default: dry run; pass --apply.
Usage: publish-hub-app.py APK --title T --school UUID [--school UUID ...] [--apply]
"""
import argparse, base64, hashlib, re, shlex, subprocess, uuid, zipfile, os
from pathlib import Path
import paramiko

HOST, API = "178.238.227.229", "https://api.robokorda.duckdns.org"
PSQL = "docker exec -i supabase-db psql -X -q -A -t -v ON_ERROR_STOP=1 -U supabase_admin -d postgres"
KEY = "$(sed -n 's/^SERVICE_ROLE_KEY=//p' /root/supabase/docker/.env | tail -n1 | tr -d '\r' | sed 's/^\"//;s/\"$//')"
AAPT = Path(os.environ["LOCALAPPDATA"]) / "Android/Sdk/build-tools/35.0.0/aapt.exe"

def run(c, cmd):
    _, o, e = c.exec_command(cmd); out, err = o.read().decode(), e.read().decode()
    if o.channel.recv_exit_status(): raise SystemExit(f"Remote command failed: {err[-800:]}{out[-300:]}")
    return out.strip()
def lit(s): return "'" + str(s).replace("'", "''") + "'"

def badging(apk: Path):
    text = subprocess.run([str(AAPT), "dump", "badging", str(apk)], capture_output=True, text=True, check=True).stdout
    pkg = re.search(r"package: name='([^']+)' versionCode='\d*' versionName='([^']*)'", text)
    icons = re.findall(r"application-icon-(\d+):'([^']+)'", text)
    icon = None
    if icons:
        path = max(icons, key=lambda x: int(x[0]))[1]
        if path.endswith(".png"):
            with zipfile.ZipFile(apk) as z: icon = "data:image/png;base64," + base64.b64encode(z.read(path)).decode()
    return pkg.group(1), pkg.group(2), icon

def main():
    p = argparse.ArgumentParser(); p.add_argument("apk", type=Path); p.add_argument("--title", required=True)
    p.add_argument("--school", action="append", required=True); p.add_argument("--apply", action="store_true")
    a = p.parse_args()
    for s in a.school:
        if not re.fullmatch(r"[0-9a-f-]{36}", s): raise SystemExit(f"Bad school id {s}")
    data = a.apk.read_bytes(); sha = hashlib.sha256(data).hexdigest(); pkg, version, icon = badging(a.apk)
    path = f"shared/{uuid.uuid4()}/{re.sub(r'[^A-Za-z0-9._-]', '_', a.apk.name)}"
    print(f"package={pkg} version={version} size={len(data)} sha256={sha[:12]} icon={'yes' if icon else 'no'} schools={len(a.school)}")
    c = paramiko.SSHClient(); c.load_system_host_keys(str(Path.home() / ".ssh/known_hosts")); c.set_missing_host_key_policy(paramiko.RejectPolicy())
    c.connect(HOST, username="root", key_filename=str(Path.home() / ".ssh/primesecure_support_ed25519"), timeout=15, allow_agent=False, look_for_keys=False)
    try:
        names = run(c, f"{PSQL} -c {shlex.quote('select string_agg(name, chr(124)) from public.schools where id in (' + ','.join(lit(s) for s in a.school) + ')')}")
        print("schools:", names)
        if names.count("|") + 1 != len(a.school): raise SystemExit("A school id was not found.")
        if run(c, f"{PSQL} -c {shlex.quote('select count(*) from public.hub_items where kind=' + lit('app') + ' and package_name=' + lit(pkg))}") != "0":
            raise SystemExit(f"{pkg} is already in the app library; manage it from the dashboard.")
        if not a.apply: print("Dry run; pass --apply."); return
        staged = f"/root/primesecure-deployments/hub-{uuid.uuid4()}.apk"
        run(c, "install -d -m 700 /root/primesecure-deployments")
        with c.open_sftp() as s:
            with s.open(staged, "wb") as h: h.write(data)
        try:
            if run(c, f"sha256sum {staged} | cut -d' ' -f1") != sha: raise SystemExit("Upload hash mismatch.")
            code = run(c, f"K={KEY}; curl -sS -o /dev/null -w '%{{http_code}}' -X POST {API}/storage/v1/object/primesecure-hub/{path} -H \"apikey: $K\" -H \"Authorization: Bearer $K\" "
                          f"-H 'content-type: application/vnd.android.package-archive' --data-binary @{staged}")
            if code != "200": raise SystemExit(f"Storage upload returned HTTP {code}.")
            back = run(c, f"K={KEY}; curl -sS {API}/storage/v1/object/primesecure-hub/{path} -H \"apikey: $K\" -H \"Authorization: Bearer $K\" | sha256sum | cut -d' ' -f1")
            if back != sha: raise SystemExit("Stored object hash mismatch; no library row created.")
        finally:
            run(c, f"rm -f {staged}")
        access = " ".join(f"insert into public.hub_access(item_id,school_id) values((select id from new_item),{lit(s)}) on conflict do nothing;" for s in a.school)
        defaults = " ".join(f"insert into public.hub_app_defaults(school_id,item_id,preinstall) values({lit(s)},(select id from new_item),true) on conflict(school_id,item_id) do update set preinstall=true;" for s in a.school)
        sql = ("begin; create temp table new_item on commit drop as with i as (insert into public.hub_items(school_id,kind,title,category,storage_path,mime_type,size,package_name,published,preinstall,version_name,sha256,icon_data) "
               f"values(null,'app',{lit(a.title)},'Notes',{lit(path)},'application/vnd.android.package-archive',{len(data)},{lit(pkg)},true,false,{lit(version)},{lit(sha)},{lit(icon) if icon else 'null'}) returning id) select id from i; "
               f"{access} {defaults} select id from new_item; commit;")
        print("library item:", run(c, f"{PSQL} <<'SQL'\n{sql}\nSQL"))
    finally:
        c.close()

if __name__ == "__main__": main()
