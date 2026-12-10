#!/usr/bin/env bash
# V28 setup modes: applies the five reviewed primesecure migrations and the device-setup function.
# Run only through deploy-v28-live.py --apply (hash-pinned bundle). Refuses partial states.
set -Eeuo pipefail
umask 077

EXPECTED_SCHOOL_ID="14eea188-73b1-40bc-8f8d-15afbea27ffa"
EXPECTED_SCHOOL_NAME="Rusununguko ZIMFEP High School"
DB_CONTAINER="supabase-db"
EDGE_CONTAINER="supabase-edge-functions"
API_URL="${PRIMESECURE_API_URL:-https://api.robokorda.duckdns.org}"
BUNDLE_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PSQL=(docker exec -i "$DB_CONTAINER" psql -X -q -A -t -v ON_ERROR_STOP=1 -U supabase_admin -d postgres)
MIGRATIONS=(20261210120000_setup_modes.sql 20261211090000_device_runtime_modes.sql 20261212090000_convert_private_device.sql 20261213090000_password_vault.sql 20261214090000_wifi_vouchers.sql)
TABLES=(system_schools setup_code_purposes private_owners device_profiles enrolment_codes password_vault password_reveals offline_unlock_codes wifi_vouchers)
FUNCTIONS=(staff_issue_typed_setup_code device_profile device_enrolment_code staff_enrol_device staff_convert_private_device staff_offline_unlock_code staff_import_vouchers staff_release_voucher device_wifi_voucher device_voucher_used)

fail(){ printf 'ERROR: %s\n' "$*" >&2; exit 1; }
[[ "$(id -u)" == "0" ]] || fail "run this script as root"
(cd "$BUNDLE_DIR" && sha256sum -c --quiet SHA256SUMS) || fail "bundle checksum mismatch"
for c in "$DB_CONTAINER" "$EDGE_CONTAINER"; do
  [[ "$(docker inspect -f '{{.State.Running}}' "$c" 2>/dev/null)" == "true" ]] || fail "$c is not running"
done
school="$("${PSQL[@]}" -c "select coalesce((select name from public.schools where id='$EXPECTED_SCHOOL_ID'),'')")"
[[ "$school" == "$EXPECTED_SCHOOL_NAME" ]] || fail "backend identity mismatch"

present=0
for t in "${TABLES[@]}"; do
  [[ "$("${PSQL[@]}" -c "select to_regclass('primesecure.$t') is not null")" == "t" ]] && present=$((present+1))
done
[[ "$present" == "0" ]] || fail "$present of ${#TABLES[@]} V28 tables already exist; refusing a partial or repeated apply"
for p in "primesecure.setup_security_events" "public.first_boot_sessions" "public.school_setup_codes"; do
  [[ "$("${PSQL[@]}" -c "select to_regclass('$p') is not null")" == "t" ]] || fail "prerequisite $p is missing"
done
for p in "public.can_manage_school(uuid)" "public.is_super_admin()" "extensions.digest(text,text)" "extensions.hmac(text,text,text)"; do
  [[ "$("${PSQL[@]}" -c "select to_regprocedure('$p') is not null")" == "t" ]] || fail "prerequisite $p is missing"
done

functions_root="$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/home/deno/functions"}}{{.Source}}{{end}}{{end}}' "$EDGE_CONTAINER")"
[[ -n "$functions_root" && -f "$functions_root/main/index.ts" && -f "$functions_root/device-setup/index.ts" ]] || fail "unexpected functions layout"

stamp="$(date -u +%Y%m%dT%H%M%SZ)"
backup="/root/primesecure-backups/v28-setup-modes-$stamp"
install -d -m 700 "$backup/functions"
docker exec "$DB_CONTAINER" pg_dump -U supabase_admin -d postgres --schema-only --schema public --schema primesecure > "$backup/schema-before.sql"
docker exec "$DB_CONTAINER" pg_dump -U supabase_admin -d postgres --data-only --table public.schools > "$backup/schools-before.sql"
cp -a "$functions_root/device-setup" "$backup/functions/device-setup"
chmod -R go-rwx "$backup"

body="$(mktemp)"; sql="$(mktemp)"; trap 'rm -f "$body" "$sql"' EXIT
build(){ # $1 = commit | rollback
  printf 'begin;\nselect pg_advisory_xact_lock(hashtext('"'"'primesecure-v28-setup-modes'"'"'));\n'
  for m in "${MIGRATIONS[@]}"; do cat "$BUNDLE_DIR/$m"; printf '\n'; done
  printf '%s;\n' "$1"
}
build rollback > "$sql"; "${PSQL[@]}" < "$sql" >/dev/null || fail "trial run (rolled back) failed; nothing was changed"
[[ "$("${PSQL[@]}" -c "select to_regclass('primesecure.device_profiles') is null")" == "t" ]] || fail "trial run left objects behind"
build commit > "$sql"; "${PSQL[@]}" < "$sql" >/dev/null

for t in "${TABLES[@]}"; do
  [[ "$("${PSQL[@]}" -c "select relrowsecurity from pg_class where oid='primesecure.$t'::regclass")" == "t" ]] || fail "primesecure.$t missing or without RLS"
  [[ "$("${PSQL[@]}" -c "select has_table_privilege('anon','primesecure.$t','select')")" == "f" ]] || fail "anon can read primesecure.$t"
done
for f in "${FUNCTIONS[@]}"; do
  [[ "$("${PSQL[@]}" -c "select count(*)>0 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='primesecure' and p.proname='$f' and p.prosecdef")" == "t" ]] || fail "function primesecure.$f missing"
  [[ "$("${PSQL[@]}" -c "select bool_and(not has_function_privilege('anon',p.oid,'execute')) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='primesecure' and p.proname='$f'")" == "t" ]] || fail "anon can execute primesecure.$f"
done
system_schools="$("${PSQL[@]}" -c "select count(*) from primesecure.system_schools")"

install -m 644 "$BUNDLE_DIR/device-setup/index.ts" "$functions_root/device-setup/index.ts"
docker restart "$EDGE_CONTAINER" >/dev/null
for _ in $(seq 1 30); do [[ "$(docker inspect -f '{{.State.Running}}' "$EDGE_CONTAINER")" == "true" ]] && break; sleep 1; done
sleep 3
env_file="$(dirname "$(dirname "$functions_root")")/.env"
ANON_KEY="$(sed -n 's/^ANON_KEY=//p' "$env_file" | tail -n 1 | tr -d '\r' | sed 's/^"//;s/"$//')"
[[ -n "$ANON_KEY" ]] || fail "ANON_KEY is missing; it was not printed"
code="$(curl -sS --retry 5 --retry-delay 2 --retry-all-errors -o "$body" -w '%{http_code}' -X POST "$API_URL/functions/v1/device-setup" \
  -H "apikey: $ANON_KEY" -H "Authorization: Bearer $ANON_KEY" -H 'content-type: application/json' \
  --data '{"action":"status","request_secret":"invalid"}')"
[[ "$code" == "401" ]] && grep -q 'invalid_request_secret' "$body" || fail "device-setup health check returned HTTP $code (backup: $backup)"
rest="$(curl -sS -o /dev/null -w '%{http_code}' "$API_URL/rest/v1/rpc/device_profile" -X POST -H "apikey: $ANON_KEY" -H "Authorization: Bearer $ANON_KEY" -H 'Content-Profile: primesecure' -H 'content-type: application/json' --data '{}')"
[[ "$rest" =~ ^(401|403)$ ]] || fail "PostgREST primesecure check returned HTTP $rest (expected the anon key to be refused)"

cat > "$backup/deployment-receipt.txt" <<RECEIPT
utc=$stamp
school_id=$EXPECTED_SCHOOL_ID
migrations=${MIGRATIONS[*]}
bundle_sha256s=$(tr '\n' ';' < "$BUNDLE_DIR/SHA256SUMS")
tables_rls=${#TABLES[@]}/${#TABLES[@]}
functions=${#FUNCTIONS[@]}/${#FUNCTIONS[@]}
system_schools=$system_schools
device_setup_health=401 invalid_request_secret
postgrest_primesecure_anon=$rest
RECEIPT
chmod 600 "$backup/deployment-receipt.txt"
printf 'SUCCESS\nBackup: %s\nSystem schools: %s\nEdge Functions: healthy\n' "$backup" "$system_schools"
