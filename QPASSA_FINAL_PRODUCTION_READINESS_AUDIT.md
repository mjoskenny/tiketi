# QPassa — Final Production Readiness Verification Audit

**Audit date:** 4 December 2026  
**Scope:** Read-only final audit of the Burundi-wide attendee, approved-organizer, and platform-administrator MVP.  
**Method:** Repository source and migration review, Git history inspection, local read-only CLI checks, `pnpm typecheck`, `pnpm build`, `pnpm audit`, and browser-preview inspection. No database writes, migrations, deployments, configuration changes, emails, reservations, or QR scans were performed.

## A. Executive summary

### Overall readiness

**CONDITIONAL GO** is the evidence-based recommendation.

The source and local validation strongly support the approved MVP scope: free reservations are server-side and locked; direct order/ticket writes are revoked; age and email eligibility are checked server-side; organizer and administrator privileges are derived from trusted database records; cancellation and archiving use guarded workflows; the check-in RPC is event-scoped and repeat/wrong-event safe; and excluded paid, agent, refund, commission, and payout RPC paths are revoked.

However, live production cannot be independently certified because the hosted migration ledger and effective database catalog, Auth settings, storage policies, Edge Function deployment/configuration, secrets, backups, monitoring, and live role journeys were not fully available to the read-only audit.

### Critical findings

- **No confirmed critical database defect found from source evidence.**
- **No live migration/RLS/catalog proof was available.** The Supabase CLI returned local migrations with blank remote entries. This does not prove that migrations 001–112 are absent or present in the hosted database; it means remote reconciliation is not established by the available tool result.
- Migration 112 was reportedly applied manually in the production SQL Editor. The repository contains the fix, but an independently verified hosted migration ledger or catalog snapshot is still required.
- Production configuration for Auth redirects/providers, storage, Edge Functions, email, backups, monitoring, and the public domain was not read directly.

### Remaining production risks

1. A live database may differ from repository migrations despite matching source intent.
2. Hosted Auth provider/redirect/email settings may still reject or misroute sign-up, recovery, or OAuth.
3. Ticket email and storage delivery may be configured incorrectly even though source code and local builds pass.
4. Account-deletion completion is request review only; actual deletion/anonymization remains an authorized human/legal operation.
5. Custom team roles remain legacy infrastructure, though direct team-management writes are closed and only check-in reads/access remain in scoped migrations.

## B. Verification matrix

| Requirement | Status | Evidence | Risk | Required action |
|---|---|---|---|---|
| Email OTP/confirmation verification | PARTIALLY VERIFIED | `src/lib/supabase.ts` uses password/OAuth signup and `create_free_ticket_order` checks `auth.users.email_confirmed_at`. Hosted Auth templates/provider settings not inspected. | HIGH | Owner verifies Auth email confirmation, templates, sender, expiry and redirect URLs in Dashboard. |
| Unverified protected functionality | VERIFIED | Reservation RPC rejects users without `email_confirmed_at`; ticket email endpoint validates `auth.getUser`; admin/organizer RPCs check trusted database state. | HIGH | Live check with an unconfirmed user. |
| Session creation, expiration and logout | PARTIALLY VERIFIED | Supabase client enables persisted sessions and auto-refresh; `signOut` is implemented. Hosted JWT expiry and refresh settings not inspected. | MEDIUM | Owner verifies Auth session/JWT settings and test logout across tabs/devices. |
| Password recovery | PARTIALLY VERIFIED | `attendee-platform/src/app/sign-in.tsx` calls `resetPasswordForEmail` and `updateUser`. Dashboard redirect/provider settings not verified. | MEDIUM | Test reset-link redirect and password update on production. |
| Age attestation enforcement | VERIFIED | `record_my_18_plus_attestation` requires auth and confirmed email; `qpassa_free_order_requires_age_attestation` trigger blocks free orders absent an attestation; attendee UI requires declaration. | HIGH | Live unconfirmed-age test, but source protection is clear. |
| Protected routes | PARTIALLY VERIFIED | App routes render access denied if missing trusted admin/organizer state. Route protection is supplemented by database RLS/RPC authorization. | MEDIUM | Live cross-role route test. |
| Account deletion request authorization | VERIFIED | `request_my_account_deletion` requires auth and creates or returns the user's open request. Table writes are RLS/procedure-controlled. | MEDIUM | Live request test and documented completion/anonymization procedure. |
| No privilege escalation through metadata | VERIFIED | `qpassa_protect_profile_role` forces inserts to `customer` and blocks role changes without platform-admin status; admin model uses `platform_administrators`, not profile role. | CRITICAL | Retain and verify trigger/function in hosted catalog. |
| Trusted authorization not client-only | VERIFIED | RLS and SECURITY DEFINER RPC checks use `auth.uid()`, organizer status, and platform-administrator assignments. | CRITICAL | Live role probe is still needed. |
| Public event discovery | VERIFIED in source/PARTIALLY in production | Migration 104 requires published, undeleted, marketplace-enabled events from approved public organizers. | MEDIUM | Live anon event/organizer query. |
| Reservation requires authenticated verified account | VERIFIED | RPC checks `auth.uid()` and `email_confirmed_at`; age attestation trigger also applies. | CRITICAL | Live behavior test. |
| Cannot reserve for another account | VERIFIED | RPC uses `auth.uid()` as `attendee_id`; request-key lookup binds customer and event. | CRITICAL | Live cross-user RPC test. |
| Cannot modify another attendee's ticket | VERIFIED | Direct order/ticket mutations revoked; cancellation selects `customer_id = auth.uid()`; ticket/email RLS is owner/admin/organizer scoped. | CRITICAL | Live direct-write and cross-user cancellation test. |
| Event/tier capacity bypass resistance | VERIFIED | Tier and event locks, tier `sold` and ticket counts, row locking, and transaction atomics are used in the final reservation RPC. | CRITICAL | Live concurrent final-ticket test already planned/executed in staging matrix. |
| Reservation limit enforcement | VERIFIED | Migration 110 adds `max_reservations_per_user`, advisory account/event locking, active-count checks, and a database trigger. | CRITICAL | Confirm hosted migration 110 and actual event values. |
| Request-key idempotency | VERIFIED | Migration 107 unique free-reference index and advisory request-key lock return the same confirmed order for replay. | HIGH | Retest concurrent replay. |
| Cancelled tickets invalid | VERIFIED | Cancellation changes ticket status to `cancelled` and order status to `cancelled`; check-in only updates `valid` tickets and returns terminal states. | HIGH | Live cancel/scan test. |
| Ticket access restricted to owner | VERIFIED | `tickets_customer_or_owner_read` allows customer, platform admin, or approved organizer owner. Direct ticket writes are revoked. | HIGH | Live cross-user ticket SELECT test. |
| Organizer applicant cannot access before approval | VERIFIED | Organizer insert is admin-only; `qpassa_is_approved_organizer_owner` and publication helper require approved status. | CRITICAL | Live applicant direct-RPC/PostgREST test. |
| Organizer privilege derives from trusted database record | VERIFIED | `organizers` `account_status`, `user_id`, and `is_platform_admin` are authoritative; client state is only presentation. | CRITICAL | Live suspended-owner test. |
| No organizer self-approval | VERIFIED | Direct organizer insert/approve status is restricted to platform administrators; owner update requires account_status remains approved. | CRITICAL | Live direct insert/update test. |
| Cross-organizer private data | VERIFIED in source | Approved-owner/RLS helper checks exact organizer ID. Migration 104 and 105 limit views and policies. | HIGH | Live cross-organization role probes. |
| Event publishing is server-enforced | VERIFIED | Event status trigger requires approved organizer; RLS owner-policy also requires approved owner. | HIGH | Live suspended/pending publisher test. |
| Cancellation requires admin review | VERIFIED | `request_event_cancellation` requires owner; `admin_review_event_cancellation` requires platform admin; event status guard blocks other cancellation. | HIGH | Live cancellation review test. |
| Archiving respects reservation history | VERIFIED | `organizer_remove_event` rejects events with an order, while archiving and cancellation guards require authorized configuration context. | HIGH | Live archive-with-history test. |
| Suspended organizers lose access | VERIFIED | Organizer-owner helper and `has_organizer_permission` require `account_status = 'approved'`; publication guard repeats that check. | CRITICAL | Live suspension and active-session test. |
| Admin privileges trusted | VERIFIED | `is_platform_admin` reads active `platform_administrators` assignment. Legacy profile-role admin rows are imported during migration 091 only. | CRITICAL | Verify only intended assignments exist in production. |
| Ordinary users cannot promote themselves | VERIFIED | Direct table policies and profile-role trigger block promotion; platform-admin set function is protected. | CRITICAL | Live direct RPC/table test. |
| Administrative actions are audited | PARTIALLY VERIFIED | Deletion, cancellation, and organizer suspension review tables/RPCs exist and record reviewer/status. Platform audit infrastructure exists. | MEDIUM | Verify rows after authorized staging/production smoke actions. |
| RLS enabled on core MVP tables | PARTIALLY VERIFIED | Source migrations enable RLS for profiles, organizers, events, tiers, orders, order items, tickets, notifications and support tables. Effective hosted state not catalog-queried. | CRITICAL | Owner/run read-only catalog query or dump. |
| Legacy excluded objects inaccessible | VERIFIED in source | Migration 104 revokes excluded RPCs and closes tables; migration 098 closes direct paid paths; payment routes are hard-coded `MVP_FREE_ONLY = true`. | HIGH | Verify effective hosted function grants and route status. |
| Migration chain 001–112 | PARTIALLY VERIFIED | Complete local migration directory exists through 112. GitHub Actions source evidence claims migration and pgTAP pass. | CRITICAL | Reconcile Supabase migration ledger and hosted function/catalog state. |
| Migration 112 production function fix | NOT VERIFIED for live catalog | Repository source contains migration 112 and a reported SQL Editor confirmation. No hosted function-definition query was available. | CRITICAL | Read-only hosted `pg_proc` query for `check_in_ticket(text,uuid)` and grants. |
| Auth provider and redirect settings | NOT VERIFIED | `supabase/config.toml` has email signup enabled; UI/provider details exist but hosted Dashboard state is unavailable. | HIGH | Owner verifies Dashboard settings. |
| Storage policies and ticket PDF access | NOT VERIFIED | Source storage policies exist, but live bucket policies and public/private status were not catalog-verified. | HIGH | Owner lists buckets and policies. |
| Edge Function deployment | NOT VERIFIED | Source has `server` function and ticket-email/payment routes. Deployment state, secrets, and JWT verification were not inspected. | HIGH | Owner verifies deployed functions and environment. |
| Ticket email delivery | NOT VERIFIED | Source claims ownership and a 10-minute claim, but live sender, DNS, Resend/SMTP/provider configuration was not inspected. | HIGH | Owner sends authorized test email. |
| Backup, monitoring and logging | NOT VERIFIED | Repository/configuration does not prove production controls. | HIGH | Owner verifies Dashboard controls and retention. |
| Domain/HTTPS | PARTIALLY VERIFIED | Vercel rewrite exists and URLs use HTTPS in product/legal copy. Actual domain/DNS/certificate not inspected. | HIGH | Owner verifies domain, redirects and certificate. |
| Production build and dependencies | VERIFIED | `pnpm typecheck` passed; `pnpm build` passed; `pnpm audit` reported no known vulnerabilities. | LOW | Retain in CI/release checklist. |
| Source maps exposed | VERIFIED | Production build used sourcemap disabled in non-development Vite mode. | LOW | Confirm deployed output uses production mode. |

## C. Security findings

### CRITICAL

No confirmed active critical defect was identified from source and local evidence.

### HIGH

#### H1 — Hosted database state is not reconciled

**Impact:** The live database can have missing migrations, stale RPC bodies, stale grants, or stale RLS policies even when source and local CI pass.  
**Evidence:** Repository has migrations 001–112. `npx supabase migration list --remote` returned local migration versions with blank remote entries; this is not sufficient to prove live application.  
**Scenario:** Migration 112 or 104 is absent/stale, leaving a wrong organizer/event authorization or legacy RPC access.  
**Required action:** Read-only remote migration/catalog verification under an authorized operator. Do not replay migrations while reconciliation is unknown.

#### H2 — Live Auth configuration is unverified

**Impact:** Signup, OAuth, OTP/reset email, redirect URLs and confirmation may fail or route to the wrong origin.  
**Evidence:** Source calls supported Auth flows, but hosted provider settings and redirect allowlists were not available.  
**Required action:** Supabase Dashboard verification and live email/OAuth/recovery tests.

#### H3 — Edge Function deployment/secrets and ticket-email delivery are unverified

**Impact:** Free reservations may succeed while email delivery or server-side event paths fail. Legacy paid routes could be deployed despite source hardening.  
**Evidence:** `sendOrderTicketEmails` calls deployed `server/tickets/send-order`; `MVP_FREE_ONLY` disables paid routes in source, but deployment state/secrets are not proven.  
**Required action:** Verify deployed function, JWT mode, CORS, email provider, DNS, secrets and `/health` without revealing values.

### MEDIUM

#### M1 — Account deletion completion is not a real deletion operation

**Impact:** `completed` status may imply full deletion/anonymization while the profile and associated records remain.  
**Evidence:** `admin_review_account_deletion_request(..., 'completed')` only changes request status. It does not delete or anonymize user data.  
**Required action:** Document and authorize a lawful deletion/anonymization procedure and execute only under the production support process.

#### M2 — Team/custom-role infrastructure still exists

**Impact:** The MVP scope excludes custom organization roles, but legacy role and membership objects remain. Migration 105/106 only expose minimal check-in context and migration 104 revoked direct writes.  
**Evidence:** `organizer_members`, `organizer_roles`, views and `has_organizer_permission` remain; only check-in reads are intentionally exposed.  
**Required action:** Confirm no UI or direct API exposes team management or grants beyond event check-in. It is not necessary to remove source infrastructure for this MVP.

#### M3 — Migration 091 can import profile-role admins

**Impact:** A historical `profiles.role = 'admin'` row is normalized into `platform_administrators` during migration 091.  
**Evidence:** `091_single_platform_admin_model.sql` inserts existing admin profiles into the trusted assignment table.  
**Required action:** Verify the hosted assignment table contains only authorized users and revoke unknown assignments through the approved process.

#### M4 — Public/legal copy references verified third-party configuration not fully established

**Impact:** The Privacy Notice may overstate or understate actual processors/configuration.  
**Evidence:** The notice discusses Supabase, Google OAuth/Maps, Resend, and analytics; production providers and data locations are not directly verified.  
**Required action:** Owner validates processor, location, retention, analytics and contact details before public legal approval.

### LOW

#### L1 — Wildcard CORS on the legacy server Edge Function

**Impact:** Broad origin allowance for the function itself. Sensitive routes validate bearer sessions or are disabled by `MVP_FREE_ONLY`; no source-confirmed unauthenticated paid mutation remains.  
**Required action:** Optional production hardening to limit allowed origins after all free-ticket/email routes are confirmed.

#### L2 — Local Vite/legacy bundle split remains large

**Impact:** Performance only. The legacy CSS remains large and scanner chunk is significant.  
**Evidence:** Final build produced a 489 kB scanner chunk and 896 kB legacy CSS.  
**Required action:** Monitor real-device performance; no launch-blocking security defect.

### INFORMATIONAL

- Public anon key in `utils/supabase/info.tsx` is a public client credential and is not a secret.
- Historical agent, payment, refund, commission, and payout tables remain for historical compatibility but RLS and RPC closure reduce active access.
- Supabase Edge function source still contains legacy payment code, but it is hard-disabled in source with `MVP_FREE_ONLY = true`.

## D. Migration reconciliation

### Repository expectations

The active repository migration chain is complete from `001` through `112`, with quarantined duplicate prefixes and absent historical prefixes left unnumbered only where intended.

Key final objects include:

- `102`: free-reservation security, profile-role guard, organizer-approved RLS, free-only platform settings.
- `103`: account deletion and event-cancellation governance RPCs, age attestation.
- `104`: public MVP visibility closure and legacy RPC/table closure.
- `105`: active check-in-member read policies and privilege hardening.
- `106`: limited scanner organization/event context views.
- `107`: reservation request-key idempotency and unique free-reference index.
- `108`: first database-level per-attendee/per-event guard.
- `109`: check-in checked-in timestamp ambiguity fix.
- `110`: configurable `max_reservations_per_user` and account/event limit enforcement.
- `111`: event-scoped check-in RPC signature.
- `112`: replaces migration-111's organizer authorization target with `selected_event.organizer_id`.

### Hosted evidence

- GitHub Actions source workflow exists and claims isolated migration reset plus pgTAP reservation/check-in tests.
- A function-only migration-112 fix was reportedly applied in the hosted SQL Editor and a follow-up read-only query reportedly confirmed the new authorization body.
- The SQL Editor change does not create a migration-ledger entry.
- `npx supabase migration list --remote` was run read-only and reported local migrations with blank remote entries. This did not establish whether production had applied, skipped, or not reconciled migrations.
- Docker/Podman was unavailable for local `supabase status`, but hosted CLI migration-list access was available.

### Exact discrepancies

1. Repository migration history cannot be proven synchronized with production migration ledger.
2. Migration 112 may exist only as an out-of-band SQL Editor function replacement and may be overwritten if the live ledger is later replayed incorrectly.
3. It is unknown whether migration 112 is represented in `supabase_migrations.schema_migrations` or equivalent hosted ledger state.
4. Effective hosted grants, RLS policies, trigger bodies, function signatures and search paths were not catalog-queried.

### Safe remediation procedure

1. Take an authorized hosted backup and export the hosted migration ledger and schema catalog.
2. Compare ledger entries, migration checksums and function/trigger/policy/grant definitions against repository migrations 001–112.
3. If migration 112 exists only as an out-of-band function replacement, preserve it and record the owner-approved remediation migration in the normal forward-only migration workflow.
4. Do not replay `001`–`112` against a database that does not match the local ledger.
5. Add a forward migration only if a real catalog discrepancy is confirmed; do not rename or mark migrations without evidence.

## E. Production configuration checklist

The platform owner must verify:

- Supabase project ref is correct and production API URL/anon key match the deployed frontend.
- Email/password signup is enabled and email confirmation is required where intended.
- Email OTP, confirmation and recovery templates are final.
- Sender domain, SPF, DKIM and DMARC are valid.
- Google OAuth provider is enabled with the correct client ID/secret and callback URL.
- Supabase Auth Site URL and redirect allowlist include the production domain and no unintended origins.
- Password recovery redirects to the deployed domain and supported reset flow.
- JWT expiry, refresh token and session settings meet operational policy.
- Public event and profile storage are public only where intended.
- Organizer application documents and private uploads use private buckets with short-lived access.
- Ticket PDF/QR access is owner-protected and not publicly indexed.
- `server` Edge Function is deployed for the correct project/ref.
- `server/tickets/send-order` is deployed and its JWT/auth behavior is correct.
- Paid payment routes are disabled at runtime and not exposed by provider secrets or UI.
- Ticket email provider/Resend/SMTP secrets are configured securely.
- Database and Edge Function environment variables are correct without exposing secret values.
- Supabase rate limits, database pool, Auth abuse protection and storage limits are appropriate.
- Daily logical backups/PITR and restore procedures are verified.
- Database, Auth, Edge Function and email logs are retained and monitored.
- Alerts exist for Auth abuse, database errors, failed reservations, failed emails and function errors.
- The public domain has valid HTTPS, DNS and redirect behavior.
- Search engine indexing and robots settings match the launch plan.
- Only authorized users exist in `platform_administrators`.
- Supabase service-role key is never in browser bundles or public environment variables.
- Analytics providers and cookie consent match the approved legal and tracking configuration.
- Support, privacy and legal contacts are monitored and approved.

## F. Release blockers

### Confirmed launch blockers

No confirmed source-level critical blocker was identified.

### Unresolved launch-blocking verification items

1. Hosted migration/RLS/grant/catalog reconciliation.
2. Live effective migration 112 check-in definition and grants.
3. Live Auth provider, redirect and email configuration.
4. Live storage and private document policies.
5. Live Edge Function deployment and ticket-email configuration.
6. Authorized live/hosted staging cross-role smoke testing.
7. Hosted administrator assignment verification.

These are release verification blockers until evidenced, not source-code defects that require another development cycle.

## G. Final release checklist

### 1. Source implementation

- [x] Free-only reservation flow implemented.
- [x] Age/email eligibility enforced server-side.
- [x] Capacity, tier and account limits implemented.
- [x] Idempotent request-key behavior implemented.
- [x] Direct order/ticket writes revoked.
- [x] Organizer/admin trusted authorization implemented.
- [x] Event cancellation and archiving guarded.
- [x] Account-deletion request workflow implemented.
- [x] Excluded legacy paid/agent/refund/commission/payout paths revoked in source.
- [x] `pnpm typecheck` passed.
- [x] `pnpm build` passed.
- [x] `pnpm audit` passed with no known vulnerabilities.

### 2. Database and security verification

- [ ] Hosted migration ledger reconciled.
- [ ] Effective migration 112 function catalog verified.
- [ ] Core RLS policies, grants and table privileges verified in production.
- [ ] Legacy excluded RPC/table access verified denied.
- [ ] Concurrent reservation test against hosted staging.
- [ ] Cross-user/cross-organizer direct-write tests completed.
- [ ] Suspended organizer and revoked administrator tests completed.
- [ ] Wrong-event/repeat-scan tests completed in hosted staging.
- [ ] Authorized platform-administrator assignment list verified.

### 3. Production configuration

- [ ] Auth providers, redirects, email and session settings verified.
- [ ] Storage buckets and policies verified.
- [ ] Edge Functions and ticket email provider verified.
- [ ] Backup, logging, monitoring and alerting verified.
- [ ] Domain, HTTPS and public indexing verified.
- [ ] Public/legal/support details verified.

### 4. Authorized deployment

- [ ] Deployment owner approves final migration state.
- [ ] Application build is deployed to the approved domain.
- [ ] Supabase configuration is deployed/confirmed without secret exposure.
- [ ] Migration ledger is reconciled before further schema changes.

### 5. Live smoke testing

- [ ] Public event discovery.
- [ ] Email signup and confirmation.
- [ ] Google OAuth.
- [ ] Password recovery/logout.
- [ ] Free reservation and idempotent retry.
- [ ] Ticket account view/PDF download.
- [ ] Ticket email delivery.
- [ ] Ticket cancellation and invalid scan.
- [ ] Organizer application and approval.
- [ ] Event creation/publication/edit.
- [ ] Event cancellation approval.
- [ ] Organizer suspension/restoration.
- [ ] Event-scoped QR scan, wrong-event rejection and repeat scan.
- [ ] Account deletion request review.
- [ ] Direct API denial for excluded features.

## H. Final recommendation

# CONDITIONAL GO

No confirmed source or local critical defect was identified, and the implementation substantially meets the approved MVP scope. Public launch remains conditional because the live Supabase migration ledger, effective catalog/RLS/grants, Auth, storage, Edge Function, email, backups, monitoring and live role journeys were not independently available for a definitive production certification.

The decision is **CONDITIONAL GO** rather than GO because hosted evidence is incomplete. It is **not NO-GO** on source evidence because no confirmed critical security defect was established.

## Five most important remaining actions

1. **Reconcile hosted migration history and effective migration 112 definition.** Obtain read-only ledger and catalog evidence; do not replay migrations.
2. **Verify effective database RLS/grants and excluded legacy RPC closure.** Confirm the live catalog, not only repository source.
3. **Verify production Auth and email configuration.** Confirm providers, redirects, confirmation, recovery, sender DNS and session settings.
4. **Verify Edge Functions, storage and ticket-email delivery.** Confirm deployed function, secrets, private/public buckets and end-to-end email.
5. **Perform authorized live/hosted staging smoke tests.** Test cross-role journeys, capacity/concurrency, cancellation, wrong-event/repeat scans and direct denials.

## Exact platform-owner involvement

The owner must provide or perform:

- Read-only access to the hosted Supabase migration ledger and schema catalog.
- Verification of the hosted `platform_administrators` assignments.
- Supabase Auth provider, redirect, email, JWT/session settings.
- Storage bucket and private-document policy review.
- Edge Function deployment, environment and secret-presence review.
- Email sender and deliverability review.
- Backup/PITR, monitoring and alert configuration review.
- Authorized live or staging test account approval.
- Live smoke-test confirmation and final deployment approval.

No password, access token, service-role key or secret value is required for this audit report.

## Source-code changes genuinely necessary

**No further source-code changes are genuinely necessary based on evidence found in this read-only audit.**

The remaining items are verification and operational controls. Any future source change should occur only if the live catalog reveals a confirmed discrepancy or a live smoke test exposes a reproducible defect.

Preserved: no source files or migrations were modified by this audit, except the separate launch-report update performed before the audit began.
