# Operations: backups, restore and disaster recovery

Written 17 December 2026. It covers what is backed up, where, how to restore, and who holds what.

## What exists

| Asset | Backup | Where | Frequency |
|---|---|---|---|
| Database (all devices, auth users, schools, guardians, vault ciphertext, app store, audit) | `pg_dump -Fc` + roles, verified with `pg_restore --list` | VPS `/root/primesecure-db-backups/{daily,weekly}` (root-only) | Nightly 02:30 (cron `/etc/cron.d/primesecure-db-backup`); 14 daily + 8 weekly kept |
| Database, off-server | Inside the encrypted secure archive | This PC `PrimeOS-Backups\secure\`, VPS `/root/primeos-backups/secure/`, flash drive, Google Drive | Each time `make-secure-backup.ps1` runs (weekly recommended) |
| Storage files (APKs, resources, wallpapers, UI releases) | rsync with hard-link snapshots | VPS `/root/storage_backup_YYYYMMDD` (4 kept) | Weekly, Sunday 02:00 |
| Migration snapshots | Automatic before every guarded migration | VPS `/root/primesecure-backups/` | Per migration |
| Signing keys + SSH key + env files | AES-256 7z with your passphrase (`make-secure-backup.ps1`) | Same places as the off-server database copy | When keys change, and with each weekly run |
| V28b firmware image | 7z, 1 GB parts + SHA256SUMS + RESTORE-README | This PC `PrimeOS-Backups\os-images\`, VPS `/root/primeos-backups/os-images/`, Google Drive, external drive | Per firmware release |
| Code | Git | GitHub `wilson3centaurus/primesecure` | Every push |

Scripts:
- `tools/maintenance/primesecure-db-backup.sh`: the nightly job, installed on the VPS;
- `tools/maintenance/make-secure-backup.ps1`: the encrypted key + database archive.

Server dashboard, schedules and firewall: see [SERVER_OPS_DASHBOARD.md](SERVER_OPS_DASHBOARD.md).

## Weekly routine (10 minutes)

1. Run `powershell -File tools\maintenance\make-secure-backup.ps1` and type the passphrase. It pulls the newest nightly dump, packs the keys, encrypts, tests and uploads to the VPS.
2. Copy the new `.7z` to the off-site flash drive, and to Google Drive (drag into the "PrimeOS Backups" folder).
3. Read the last lines of `/var/log/primesecure-db-backup.log`. Every night should say `backup ok` with device and auth-user counts that only go up.

## Restore the database (new or same server)

1. Get a dump: the VPS `daily/primesecure-<stamp>/postgres.dump` and `roles.sql`, or extract the secure archive with the passphrase. Check `sha256sum -c SHA256SUMS`.
2. On a fresh self-hosted Supabase (same version family as `/root/supabase/docker`), stop the API containers so nothing writes:
   ```
   docker compose stop kong rest auth realtime storage functions
   ```
3. Restore the roles first:
   ```
   docker exec -i supabase-db psql -U supabase_admin -d postgres < roles.sql
   ```
   Errors for roles that already exist are expected.
4. Restore the data:
   ```
   docker exec -i supabase-db pg_restore -U supabase_admin -d postgres --clean --if-exists --no-owner --role=supabase_admin < postgres.dump
   ```
   Review the errors: extension and ownership notices are normal on a fresh stack.
5. Restore the storage files: copy `storage_backup_*` back into `/root/supabase/docker/volumes/storage/`.
6. Start the stack. Check `select count(*) from public.devices`, `auth.users`, and that the dashboard logs in.
7. If the server IP changed, point `api.robokorda.duckdns.org` (later the company domain) at it and renew the certificate. Devices reconnect on their own; their auth users came back with the dump.

**Drill:** once a month, restore the newest dump into a scratch database (`createdb restore_drill`), count the rows, then drop it. A backup is only proven by a restore.

## Restore the keys

Extract `primesecure-secure-<date>.7z` (7-Zip, passphrase). Then:
- `keys\fleet-agent\debug.keystore` → `%USERPROFILE%\.android\debug.keystore`;
- `keys\student-ui\primesecure-ui-signing.pem` and `keys\ssh\*` → `%USERPROFILE%\.ssh\`;
- `keys\firmware-dev\` → `PrimeOS-RoboKorda\keys\development\`.

Verify the first agent build with `apksigner verify --print-certs`: the signer SHA-256 must be `9f83efe0a3d3399f899619ef35eb43df4f51f8c61e237bf1b547dce3482eaa79`.

## Disaster scenarios

| Scenario | Impact | Recovery |
|---|---|---|
| Laptop lost/stolen | Keys exposed if not encrypted; building stops | Restore keys on a new PC from the archive; rotate the SSH key (remove the old public key from the VPS `authorized_keys`); rotate the Vercel secrets; plan the fleet key rotation (see the security review) |
| VPS disk failure | Dashboard and devices lose the server; devices keep working offline with cached policy | New VPS; restore the database + storage from the latest off-server copy; repoint DNS |
| VPS compromised | Attacker could read student data and send policy/commands | Take it offline; rebuild on a clean host from backups taken before the compromise; rotate the JWT secret, service keys, the vault key and the DB passwords; force staff password resets |
| Vercel account loss | Dashboard down; UI releases stop | Redeploy the dashboard from Git to a new Vercel project or any Node host; re-add the env vars from the secure archive |
| GitHub loss | Code history | Local clones on this PC; push to a new remote |
| Fleet signing key lost | No more agent updates | Restore from the archive. Without any copy: firmware reflash with a new key (station visit per device). This is why there are three copies |

## Who holds what (fill in)

| Item | Custodian 1 | Custodian 2 |
|---|---|---|
| Secure archive passphrase | | (trusted second person, sealed envelope) |
| VPS provider account (Contabo) + 2FA | | |
| Vercel account + 2FA | | |
| GitHub org owner + 2FA | | |
| DuckDNS / future domain registrar + 2FA | | |
| Supabase dashboard admin password (`DASHBOARD_PASSWORD`) | | |
