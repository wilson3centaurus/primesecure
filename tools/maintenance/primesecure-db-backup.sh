#!/usr/bin/env bash
# Nightly PrimeSecure database backup (installed at /usr/local/sbin/primesecure-db-backup.sh).
#
# Dumps the whole Supabase "postgres" database (auth users of every PrimeBook and staff
# member, public + primesecure schemas, storage metadata) in pg_dump custom format, plus the
# cluster roles. Each dump is checked with pg_restore --list before it is kept.
#
# Keeps 14 nightly and 8 weekly (Sunday) dumps under /root/primesecure-db-backups (root only).
# Files on this server are as sensitive as the database itself: copies that leave the
# server must be encrypted (see docs/OPERATIONS_BACKUP_AND_RECOVERY.md).
#
# Cron: 30 2 * * * root /usr/local/sbin/primesecure-db-backup.sh >> /var/log/primesecure-db-backup.log 2>&1
set -euo pipefail
umask 077
ROOT=/root/primesecure-db-backups
NEED_MB=2048
mkdir -p "$ROOT/daily" "$ROOT/weekly"
free_mb=$(df --output=avail -BM / | tail -1 | tr -dc 0-9)
[ "$free_mb" -ge "$NEED_MB" ] || { echo "$(date -Is) ABORT: only ${free_mb}M free"; exit 1; }

stamp=$(date +%Y%m%dT%H%M%S)
tmp="$ROOT/daily/.primesecure-$stamp.partial"
out="$ROOT/daily/primesecure-$stamp"
mkdir -p "$tmp"
docker exec supabase-db pg_dump -U supabase_admin -d postgres -Fc -Z 6 > "$tmp/postgres.dump"
docker exec supabase-db pg_dumpall -U supabase_admin --roles-only > "$tmp/roles.sql"
# A dump that pg_restore cannot read is not a backup.
docker exec -i supabase-db pg_restore --list < "$tmp/postgres.dump" > "$tmp/contents.txt"
tables=$(grep -c " TABLE DATA " "$tmp/contents.txt" || true)
[ "$tables" -gt 20 ] || { echo "$(date -Is) ABORT: dump lists only $tables tables"; rm -rf "$tmp"; exit 1; }
docker exec supabase-db psql -U supabase_admin -d postgres -Atc \
  "select 'devices='||count(*) from public.devices; select 'auth_users='||count(*) from auth.users;" > "$tmp/counts.txt"
(cd "$tmp" && sha256sum postgres.dump roles.sql > SHA256SUMS)
mv "$tmp" "$out"
# Sunday: keep a weekly copy (hard link, no extra space).
if [ "$(date +%u)" = 7 ]; then cp -al "$out" "$ROOT/weekly/$(basename "$out")"; fi
find "$ROOT/daily" -mindepth 1 -maxdepth 1 -name "primesecure-*" | sort | head -n -14 | xargs -r rm -rf --one-file-system --
find "$ROOT/weekly" -mindepth 1 -maxdepth 1 -name "primesecure-*" | sort | head -n -8 | xargs -r rm -rf --one-file-system --
echo "$(date -Is) backup ok: $out $(du -sh "$out" | cut -f1) tables=$tables $(tr '\n' ' ' < "$out/counts.txt")"
