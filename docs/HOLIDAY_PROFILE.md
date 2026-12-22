# Holiday profile

During school holidays a PrimeBook is nearly fully unlocked (USB, Bluetooth, apps, Settings). When term starts the
school's own policy applies again. Migration `20261222180000_holiday_profile.sql`; dashboard page **Holiday profile**
(RoboKorda admins) and a panel on every PrimeBook page.

## How it works (no agent update)
The agent already enforces whatever `effective_policy()` (check-in) and `device_hub().management` say. Both are wrapped:
while a PrimeBook is "on holiday" the wrappers relax the answer; otherwise they return it untouched. The school's saved
policy is never edited, so ending a holiday needs no restore step. Changes reach PrimeBooks through the existing
`queue_device_sync` (realtime) signal.

## Who is on holiday (first match wins)
1. master switch off (`holiday_profile.enabled`) -> nobody
2. PrimeBook override `off` -> no, even in the holidays
3. PrimeBook override `on` (test button, 24 h) -> yes
4. school mode `on` -> yes
5. school mode `auto` and today is inside a **confirmed** holiday period -> yes

New schools are `off`. Dates are in Africa/Harare time. Unconfirmed periods never act.

## What it relaxes (profile, editable)
USB, Bluetooth, apps (hidden/blocked/"approved apps only"/file managers), Settings + network settings; optionally app
installs from other sources and the web filter. Always kept: factory-reset block, debugging block, extra users, the agent.

## Notices
`primesecure.holiday_tick()` runs hourly (`tools/maintenance/primesecure-holiday-tick.cron`; this server has no
pg_cron). For schools on `auto` it sends each PrimeBook an ordinary message 3 days before a holiday starts and 3 days
before school opens, once per school per period (`holiday_notices`).

## Calendar
Seeded from the Ministry of Primary and Secondary Education: 2026 terms 13 Jan-1 Apr, 12 May-6 Aug, 8 Sep-3 Dec;
2027 terms 12 Jan-25 Mar, 4 May-5 Aug, 7 Sep-2 Dec (2027 School Calendar, Ministry post of 6 Oct 2026). 2028 only has
the Term 1 opening (11 Jan 2028) published, so no 2028 holidays are seeded: add them on the page when released.

## Test
Throwaway Postgres with stand-in tables: 49 checks (relaxing, overrides, master switch, unconfirmed dates, notices once
only, sync signalling, permissions). See the PR for the run.
