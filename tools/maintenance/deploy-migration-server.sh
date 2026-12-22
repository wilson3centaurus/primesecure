#!/usr/bin/env bash
# Applies ONE reviewed primesecure migration (SHARED_DB_RULES.md §6). Run only via deploy-migration.py.
# Args: MIGRATION_FILE "table1 table2" "func1 func2"   (objects the migration must create in primesecure)
set -Eeuo pipefail
umask 077
EXPECTED_SCHOOL_ID="14eea188-73b1-40bc-8f8d-15afbea27ffa"
EXPECTED_SCHOOL_NAME="Rusununguko ZIMFEP High School"
DB_CONTAINER="supabase-db"
API_URL="${PRIMESECURE_API_URL:-https://api.robokorda.duckdns.org}"
BUNDLE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PSQL=(docker exec -i "$DB_CONTAINER" psql -X -q -A -t -v ON_ERROR_STOP=1 -U supabase_admin -d postgres)
MIGRATION="$1"; read -r -a TABLES <<<"$2"; read -r -a FUNCTIONS <<<"$3"
fail(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[[ "$(id -u)" == "0" ]] || fail "run as root"
(cd "$BUNDLE_DIR" && sha256sum -c --quiet SHA256SUMS) || fail "bundle checksum mismatch"
[[ "$(docker inspect -f '{{.State.Running}}' "$DB_CONTAINER" 2>/dev/null)" == "true" ]] || fail "$DB_CONTAINER is not running"
[[ "$("${PSQL[@]}" -c "select coalesce((select name from public.schools where id='$EXPECTED_SCHOOL_ID'),'')")" == "$EXPECTED_SCHOOL_NAME" ]] || fail "backend identity mismatch"
for t in "${TABLES[@]}"; do [[ "$("${PSQL[@]}" -c "select to_regclass('primesecure.$t') is null")" == "t" ]] || fail "primesecure.$t already exists; refusing a repeated or partial apply"; done
for f in "${FUNCTIONS[@]}"; do [[ "$("${PSQL[@]}" -c "select count(*)=0 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='primesecure' and p.proname='$f'")" == "t" ]] || fail "primesecure.$f already exists"; done

stamp="$(date -u +%Y%m%dT%H%M%SZ)"; backup="/root/primesecure-backups/${MIGRATION%.sql}-$stamp"
install -d -m 700 "$backup"
docker exec "$DB_CONTAINER" pg_dump -U supabase_admin -d postgres --schema-only --schema primesecure > "$backup/primesecure-schema-before.sql"
chmod -R go-rwx "$backup"

sql="$(mktemp)"; trap 'rm -f "$sql"' EXIT
build(){ printf 'begin;\nselect pg_advisory_xact_lock(hashtext(%s));\n' "'primesecure-migration'"; cat "$BUNDLE_DIR/$MIGRATION"; printf '\n%s;\n' "$1"; }
build rollback > "$sql"; "${PSQL[@]}" < "$sql" >/dev/null || fail "trial run (rolled back) failed; nothing was changed"
for t in "${TABLES[@]}"; do [[ "$("${PSQL[@]}" -c "select to_regclass('primesecure.$t') is null")" == "t" ]] || fail "trial run left objects behind"; done
build commit > "$sql"; "${PSQL[@]}" < "$sql" >/dev/null

for t in "${TABLES[@]}"; do
  [[ "$("${PSQL[@]}" -c "select relrowsecurity from pg_class where oid='primesecure.$t'::regclass")" == "t" ]] || fail "primesecure.$t missing or without RLS"
  [[ "$("${PSQL[@]}" -c "select has_table_privilege('anon','primesecure.$t','select')")" == "f" ]] || fail "anon can read primesecure.$t"
  [[ "$("${PSQL[@]}" -c "select has_table_privilege('authenticated','primesecure.$t','insert')")" == "f" ]] || fail "authenticated can write primesecure.$t"
done
for f in "${FUNCTIONS[@]}"; do
  [[ "$("${PSQL[@]}" -c "select bool_and(p.prosecdef) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='primesecure' and p.proname='$f'")" == "t" ]] || fail "primesecure.$f missing or not security definer"
  [[ "$("${PSQL[@]}" -c "select bool_and(not has_function_privilege('anon',p.oid,'execute')) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='primesecure' and p.proname='$f'")" == "t" ]] || fail "anon can execute primesecure.$f"
done
sleep 2
env_file="/root/supabase/docker/.env"
ANON_KEY="$(sed -n 's/^ANON_KEY=//p' "$env_file" | tail -n 1 | tr -d '\r' | sed 's/^"//;s/"$//')"
[[ -n "$ANON_KEY" ]] || fail "ANON_KEY missing (not printed)"
pub="$(curl -sS -o /dev/null -w '%{http_code}' "$API_URL/rest/v1/schools?select=id&limit=1" -H "apikey: $ANON_KEY" -H "Authorization: Bearer $ANON_KEY")"
ps=""
for f in "${FUNCTIONS[@]}"; do # a function that takes parameters answers 404 to an empty call; any refusal proves exposure
  ps="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "$API_URL/rest/v1/rpc/$f" -H "apikey: $ANON_KEY" -H "Authorization: Bearer $ANON_KEY" -H 'Content-Profile: primesecure' -H 'content-type: application/json' --data '{}')"
  [[ "$ps" =~ ^(401|403)$ ]] && break
done
# Functions that all take parameters answer 404 to that empty call; a new table needs no arguments.
if [[ ! "$ps" =~ ^(401|403)$ && ${#TABLES[@]} -gt 0 ]]; then
  ps="$(curl -sS -o /dev/null -w '%{http_code}' "$API_URL/rest/v1/${TABLES[0]}?select=*&limit=1" -H "apikey: $ANON_KEY" -H "Authorization: Bearer $ANON_KEY" -H 'Accept-Profile: primesecure')"
fi
[[ "$pub" =~ ^(200|401)$ ]] || fail "PostgREST public check returned $pub (backup: $backup)"
[[ "$ps" =~ ^(401|403)$ ]] || fail "PostgREST primesecure RPC check returned $ps, expected anon to be refused (backup: $backup)"
cat > "$backup/deployment-receipt.txt" <<RECEIPT
applied_at=$(date -u +%FT%TZ)
migration=$MIGRATION
sha256=$(sha256sum "$BUNDLE_DIR/$MIGRATION" | cut -d' ' -f1)
backup=$backup
tables_rls_ok=${#TABLES[@]}
functions_ok=${#FUNCTIONS[@]}
postgrest_public=$pub
postgrest_primesecure_anon=$ps
RECEIPT
chmod 600 "$backup/deployment-receipt.txt"
printf 'SUCCESS\nBackup: %s\nPostgREST public=%s primesecure(anon)=%s\n' "$backup" "$pub" "$ps"
