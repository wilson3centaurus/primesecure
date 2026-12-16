# Roadmap: from 350 to 2,300+ student devices (and a new brand)

Written 17 December 2026. Context: the December batch is 81 loaded so far with a target of 350 by 19 December. About **2,300 student devices** arrive in January, and the company intends to enter this market seriously under a new name and brand.

## 1. Before January (must-do)

| # | Item | Why |
|---|---|---|
| 1 | Close the open server ports and SSH password login (security review items 1–2) | The fleet database is currently reachable from the internet |
| 2 | Encrypted key backups in three places, plus a second custodian | Lose the fleet key, lose the fleet |
| 3 | **Rotate the fleet signing key** to a real release key with v3 key rotation, and embed the new-key agent in the January firmware | The debug keystore is not acceptable for 2,600 devices |
| 4 | **Own domain** for the API and dashboard (from the new brand), with the agent shipping both names during the transition | DuckDNS is a single, weak point of control |
| 5 | **Dedicated production server** (or managed Supabase Pro) sized for ~3,000 devices, plus automatic off-site backups and a standby | The shared VPS is fine for 100 devices, not for 3,000 |
| 6 | MFA for super admins and school admins | Staff passwords control devices and student data |
| 7 | A flashing-station SOP and a station kit (see below) | 2,300 devices in weeks needs a production line, not a desk |
| 8 | V29 firmware with only: new-key agent, new domain, current preload | One change set, tested on 1 → 5 → 50 units |

## 2. Scale numbers to plan for

- **Flashing:** V28b takes roughly 8–12 minutes per unit on a USB-2 station, plus first boot.
  - With 4 stations × 3 cables that is ~60–90 units an hour, so **2,300 units = 3–5 working days** of a 4–6 person line, including enrolment and QA.
  - Practise the line with the December batch's last 100.
- **Server load:** each device checks in every few minutes and syncs the hub. 3,000 devices means roughly 10–30 requests a second at peaks (morning boot, after school). That needs connection pooling, indexes on the device tables, and Realtime sized for 3,000 sockets.
  - Load-test with a device simulator before January.
- **Storage:** app APKs and resources are downloaded per device. Keep big content in the factory preload (it costs no data) and serve only deltas from the server. 2,300 devices × 1 GB of app downloads would cost real bandwidth.
- **Support:** about 1 support request per 20 devices in the first month. Staff the dashboard's support inbox and keep reasons and macros ready.

## 3. Product goals (2027)

1. **School success features:** class groups, timetables (school hours vs home), teacher push of notes and assignments, exam/lock mode, attendance via device check-in, parent app/portal (reports, screen time, location consent).
2. **Offline-first content:** the curriculum library per form and subject (ZIMSEC), synced at school over Wi-Fi, with a content-pack update path that needs no reflash.
3. **App Store maturity:** request → approve → install in one flow; an approved catalogue shared across schools; usage analytics per app; auto-update of approved apps.
4. **Fleet health:** battery and storage health alerts, crash reporting from the agent, staged rollouts (1% → 10% → 100%) for agent and UI releases with automatic halt on errors.
5. **Recovery protection:** get OEM cooperation for the recovery signing key (the documented blocker), so stock-recovery factory reset can be guarded.
6. **Licensing / commercial:** per-device subscription state (already modelled as RoboKorda licence state), school invoicing, and device-to-school transfer.

## 4. The new brand: practical checklist

The name is the bosses' call. Engineering impact and order of work:

1. **Choose the name, then secure it the same day:** domain(s) (.com plus the local TLD), social handles, and a trademark search/filing in Zimbabwe and the target markets.
2. **Technical identity:**
   - API domain `api.<brand>`, dashboard `app.<brand>`, docs `docs.<brand>`;
   - email domain with SPF/DKIM/DMARC.
3. **What can change without a reflash:**
   - dashboard name, logo and colours;
   - student UI name, logo, theme and copy (signed UI release);
   - the agent's visible app name and icon (agent OTA, same package).
4. **What needs care:**
   - **keep the Android package name** `com.robokorda.primesecure`. Changing it means a new app, a new Device Owner and a reflash;
   - firmware boot animation and setup text change only with the next firmware (V29 for the January batch);
   - the PrimeOS name and PrimeBook hardware branding belong to the OEM. Agree co-branding terms in writing.
5. **Legal and trust:**
   - a privacy policy and a children's data policy (Zimbabwe Cyber and Data Protection Act 2021: data controller registration with POTRAZ, consent from parents, data minimisation, breach notification);
   - a published security contact;
   - a school data-processing agreement.

## 5. Working model going forward

- Keep the method that worked: PR per feature, tests, guarded migrations, operator approval per production action, one firmware change per version, OTA for everything else.
- Add three habits:
  - a weekly backup routine (`OPERATIONS_BACKUP_AND_RECOVERY.md`);
  - a staging environment (a second Supabase project + Vercel preview) for testing migrations before production;
  - a release calendar (agent and UI releases on fixed days, never on flashing days).
- Field feedback loop: collect bugs from the December batch in the dashboard's support inbox. Triage weekly into GitHub issues, with labels firmware / agent / UI / server.
