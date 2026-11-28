> **Historical baseline:** This report predates the latest source remediation. See [QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md](QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md) for the current checks, changes, and release gates.

# QPassa — Full MVP Product, Architecture, Progress & Security Audit

**Audit date:** 28 November 2026  
**Approved scope used:** attendee, organizer, and platform administrator; event discovery, free reservations, event management, and ticket validation. No agents, team roles, paid tickets, payment processing, commissions, wallets, settlements, or paid refunds.  
**Recommendation:** **No-Go** for public launch.  
**MVP implementation progress:** **approximately 55%**.  
**Verified launch readiness:** **approximately 20%**.

The percentages are engineering estimates against the supplied MVP scope. The implementation percentage counts only required MVP work; future agent, payment, team, and payout features do not increase it. Launch readiness is lower because several source-level authorization and reservation-integrity problems remain, the TypeScript check fails, and no live staging environment was verified.

## A. Executive summary

The repository has a real attendee application, an organizer dashboard, an administrator dashboard, Supabase integration code, application review and document workflows, a free-ticket reservation RPC, and ticket scanning. The current Vite production build succeeds.

The platform is not ready for real attendees. The most important problems are:

1. **Organizer approval can be bypassed through direct database writes.** The organizer owner policy permits `INSERT` when `account_status = 'approved'`, and that status defaults to approved. This can allow a regular signed-in account to create an approved organizer and publish events without application review.
2. **Direct table writes bypass trusted reservation and issuance logic.** Policies allow attendees to insert their own orders and organizers to write orders, ticket tiers, and tickets. Those writes do not have to use the free reservation transaction, inventory lock, or ticket issuance checks.
3. **The free reservation RPC violates the one-ticket-per-account rule.** It accepts quantities from one to six, permits group tiers, does not check for a previous reservation for the same account/event, and accepts a holder email unrelated to the signed-in user.
4. **Excluded paid and agent workflows remain active.** Agent routes, assignment-based manual paid sales, public agent discovery, payment-provider endpoints, paid ticket tier creation, teams, and financial workflows remain in the UI/backend. The current source explicitly preserves agent sales as a paid-ticket path.
5. **Required attendee and governance workflows are incomplete.** The attendee app has no reservation cancellation, ticket PDF download, post-reservation email call, notification inbox, password-recovery flow, or account-deletion request. The admin app has no organizer suspension, account deactivation-request, event-cancellation-request, or soft-delete restoration workflow.

The static audit did not connect to Supabase or inspect a deployed database. The migration files describe intended state, not proof of what is deployed. Do not launch until the current migration history and access policies are inspected in staging and the findings below are corrected.

## B. MVP feature inventory

| Feature | MVP requirement | Current status | Evidence / file path | Required action |
|---|---|---|---|---|
| Public event discovery | Browse published events | Implemented but not verified | `attendee-platform/src/app/data.tsx`; `attendee-platform/src/app/pages.tsx` | Verify anonymous reads and production event data in staging. |
| Search, filters, categories | Search and filter event listings | Implemented but not verified | `attendee-platform/src/app/pages.tsx`; `src/lib/eventCategories.ts` | Exercise filters against real categories and empty/error states. |
| Event details | Show event, organizer, date, venue, ticket availability | Implemented but not verified | `attendee-platform/src/app/data.tsx`; `attendee-platform/src/app/pages.tsx` | Verify published-event and private-organizer visibility rules in staging. |
| Email/password and Google sign-in | Attendees can register and sign in | Implemented but not verified | `attendee-platform/src/app/sign-in.tsx`; `src/lib/supabase.ts` | Verify email confirmation, OAuth redirects, session expiry, and logout using production auth settings. |
| Password recovery | User can recover a forgotten password | Missing | `attendee-platform/src/app/sign-in.tsx`; Help Centre text in `attendee-platform/src/app/account.tsx` | Add a recovery flow or remove the inaccurate Help Centre promise. |
| Registration age rule | Match the published 18+ account rule | Missing | Signup form in `attendee-platform/src/app/sign-in.tsx`; Terms in `attendee-platform/src/app/pages.tsx` | Add the required age confirmation/enforcement or change the approved policy wording. |
| Free ticket reservation | One free ticket per attendee account per event | Broken | `supabase/migrations/099_free_ticket_checkout_only.sql` | Enforce one reservation server-side, bind holder identity to authenticated user, and make requests idempotent. |
| Inventory and capacity | Prevent duplicate reservations and overselling | Partially implemented | RPC locks a tier in `099_free_ticket_checkout_only.sql`; organizer capacity form in `src/pages/OrganizerDashboardPage.tsx` | Keep the tier lock; move aggregate event capacity and `sold` integrity checks into backend-controlled writes. |
| Booking confirmation | Confirm successful reservation and issue ticket | Implemented but not verified | `FreeTicketCheckout` in `attendee-platform/src/app/pages.tsx`; RPC in `099_free_ticket_checkout_only.sql` | Verify a real reservation, transaction rollback, and ticket visibility in staging. |
| Ticket account/history | Show orders and issued tickets, including past reservations | Implemented but not verified | `attendee-platform/src/app/data.tsx`; `attendee-platform/src/app/account.tsx` | Exercise owner-only reads, used tickets, past events, and cancelled-state displays. |
| Ticket QR | Display QR codes for issued tickets | Implemented but not verified | `attendee-platform/src/app/account.tsx`; `attendee-platform/src/app/ticket-code.tsx` | Verify scanner compatibility and that QR values are only available to the attendee and authorized event staff. |
| Downloadable ticket PDF | Download or print a ticket PDF | Missing | No attendee PDF/download implementation found under `attendee-platform/src`; `jspdf` use is in excluded `src/pages/AgentTicketPage.tsx` | Add a scoped attendee PDF only after keeping its content tied to an authorized ticket. |
| Confirmation email | Email issued tickets after a free reservation | Missing | Checkout does not call `sendOrderTicketEmails`; sender exists in `src/lib/ticketEmail.ts` and Edge Function `supabase/functions/server/index.tsx` | Call a rate-limited, owner-authorized email operation after reservation and report delivery separately from issuance. |
| In-app notifications | Show relevant reservation/event notifications | Partially implemented | Notification schema/triggers in migrations 010, 024–027; attendee route list in `attendee-platform/src/app/routes.tsx` has no notification page | Add an attendee notification view or clearly defer it; test recipient scoping. |
| Reservation cancellation | Attendee can cancel before event start; ticket becomes invalid | Missing | No attendee cancel action or free-reservation cancellation RPC found; account pages only display statuses | Add an atomic owner-authorized cancellation path, decrement inventory once where appropriate, and invalidate tickets. |
| Profile and account security | Edit profile and manage password | Partially implemented | `attendee-platform/src/app/attendee.tsx` | Add recovery and deletion-request flows; verify profile role cannot be changed by a user. |
| Account deletion request | Request deletion and handle retention exceptions | Missing | No attendee deletion-request route/RPC/Edge Function found | Provide a documented request path and authorized deletion/anonymization process. |
| Organizer application and documents | Apply with details and private verification documents | Implemented but not verified | `src/pages/OrganizerSetupPage.tsx`; migrations 088, 101 | Test submission/reapplication, verified-email requirement, document upload and private admin review. |
| Organizer approval gate | Admin approval required before organizer tools/events | Broken | `supabase/migrations/088_application_access_verification.sql` and `092_phase3_platform_admin_governance.sql` | Prevent applicant-side direct `organizers` insertion; create approved organizations only through the review RPC. |
| Organizer event management | Approved organizer can create, edit, and publish events | Partially implemented | `src/pages/OrganizerDashboardPage.tsx`; event RLS in migration 092 | After closing the approval bypass, test owner-only access and ensure all writes pass backend validation. |
| Free-only ticket tiers | Organizers configure free categories and inventory | Broken | Event wizard permits paid prices and defaults a new tier to `30000` BIF in `src/pages/OrganizerDashboardPage.tsx`; RPC 099 rejects paid reservations only | Make all new MVP tiers free and enforce zero-price tiers in the database. |
| Capacity increases and reports | Capacity/inventory remains consistent and reports match reservations | Partially implemented | Wizard checks tier sum against capacity in `src/pages/OrganizerDashboardPage.tsx`; reservation RPC only checks selected tier | Enforce total event capacity and tier capacity on the server; verify reports against issued tickets. |
| Notify attendees of important event changes | Attendee receives relevant event updates | Partially implemented | Trigger code in `supabase/migrations/024_complete_notifications.sql`; no attendee notification surface | Verify trigger conditions/recipients and expose or explicitly defer in-app delivery. |
| Organizer cancellation request | Organizer asks admin to cancel event | Missing | No event cancellation request workflow/table found; organizer can directly change event status | Add request and admin decision workflow, keeping direct organizer cancellation actions constrained. |
| Delete only empty events; soft-delete | Preserve event/ticket history | Broken | `deleteEvent` directly deletes in `src/pages/OrganizerDashboardPage.tsx`; event RLS is `FOR ALL` in migration 092; baseline foreign keys null event references/cascade tiers | Replace hard delete with a backend check for zero reservations and soft-delete/archive behavior. |
| Admin application review | Approve/reject applications and inspect documents | Implemented but not verified | `src/pages/PlatformAdminGovernancePage.tsx`; RPC in migration 092; private storage policy in 101 | Verify trusted admin-only RPCs and short-lived document links in staging. |
| Admin organizer suspension | Suspend organizer account and revoke access | Missing | Governance UI exposes applications, verification, and audit; no suspend action found in `src/pages/PlatformAdminGovernancePage.tsx` | Add a permission-checked suspension action and verify it blocks all organizer writes. |
| Admin deactivation requests | Review organizer/account deactivation requests | Missing | No request workflow found in current source/migrations | Add only if this is an approved MVP support operation; define data retention and decision audit. |
| Admin event moderation | Hide/cancel inappropriate events | Partially implemented | `admin_set_event_status` in migration 090; UI in `src/pages/AdminDashboardPage.tsx` | Keep permission-checked status changes; add request handling and restoration only with an explicit soft-delete model. |
| Admin restore soft-deleted events | Restore eligible archived records | Missing | No soft-delete field/restore workflow found | Implement with the soft-delete model; do not treat cancelled status as soft deletion. |
| Admin platform settings and audit | Manage settings and review security/moderation activity | Implemented but not verified | `src/pages/AdminDashboardPage.tsx`; `src/pages/PlatformAdminGovernancePage.tsx`; migrations 089–092 | Verify effective admin assignment, audit coverage, and final RLS in staging. |

## C. Excluded feature inventory

The brief says preserve future code and data, but prevent excluded features from being reachable or affecting the MVP. The source is not currently isolated from these features.

| Excluded feature | Current state and evidence | MVP treatment |
|---|---|---|
| Agent dashboard and agent ticket page | Legacy routes are mounted for `/agent-dashboard` and `/agent-ticket` by `src/main.tsx`; pages are in `src/pages/AgentDashboardPage.tsx` and `src/pages/AgentTicketPage.tsx`. | Hide navigation and deny access to these routes for the MVP. Keep source for a later phase. |
| Agent invitations and assignments | Organizer UI and tables/RPCs remain in `src/pages/OrganizerDashboardPage.tsx`, migrations 093–094, and the auth context. | Disable UI entry points and new assignment/invitation writes. Restrict the associated RPCs until an agent phase is approved. |
| Public agent discovery | `get_public_event_ticket_agents` is granted to `anon` and returns agent identity/avatar plus organizer contact fields in migration 098. | Revoke public execute access for MVP. It is unnecessary for attendee free reservations and exposes agent/contact data. |
| Manual cash/mobile-money sales | `record_agent_manual_sale` and agent sale paths remain in migration 094; migration 098 explicitly describes agent sale as the supported paid-ticket issuance path. | Disable the route and RPC grants on the MVP deployment. Do not delete the migration or historical sale records. |
| Agent commissions, cash handover, wallets, withdrawals | Tables/functions and dashboard paths remain in migrations 043–045, 066, 093–096 and `src/pages/AgentDashboardPage.tsx`; some withdrawal phases are postponed under `supabase/postponed`. | Hide and server-disable. Do not create or settle financial records for the MVP. |
| Paid attendee checkout and payment providers | Authenticated payment initialization/status, demo completion, and webhook routes remain in `supabase/functions/server/index.tsx`; provider adapters are in `supabase/functions/server/payments.ts`. | Disable provider initialization and demo routes for the MVP, regardless of hidden buttons. Keep webhook verification code dormant. |
| Paid ticket tiers | Organizer editor allows nonzero prices and defaults a new tier to 30,000 BIF; attendee checkout blocks selection but displays paid tiers as unavailable. | Enforce zero-price tiers at the database boundary and keep unavailable legacy tiers from being treated as reservable. |
| Organizer teams, managers, scanners, custom permissions | `organizer_members`, `organizer_roles`, membership UI, `has_organizer_permission`, and `can_validate` are active in `AuthContext`, `OrganizerDashboardPage`, and migrations 017–020, 092–093. | Hide team management and restrict MVP access to the approved organizer owner plus platform admins. Preserve tables and future permission code. |
| Organizer subscriptions, fees, payouts, refunds, financial reports | UI sections and tables/RPCs remain in `OrganizerDashboardPage.tsx` and migrations 060–070, 082, 092, 095. | Hide and disable payment/financial actions. Keep historical records read-only where required for support. |
| Paid-ticket refunds and payment reconciliation | Refund UI/RPCs and payment-attempt/transaction records remain in migrations 060, 063, 066, 094–095. | Defer paid refunds/reconciliation. Do not advertise or run those flows for free reservations. |

The current attendee pages still mention agents in Help, About, Privacy, and Terms content. The prior `QPASSA_MVP_IMPLEMENTATION_REPORT.md` and `QPASSA_MVP_LAUNCH_PLAN.md` also describe an agent-only purchase journey. Those materials conflict with the approved free-reservation MVP and need an editorial update before launch.

## D. Authentication and security findings

### D1. Critical — Applicants can create an approved organizer directly

- **Evidence:** `supabase/migrations/088_application_access_verification.sql:81` gives `organizers.account_status` a default of `approved`. `supabase/migrations/092_phase3_platform_admin_governance.sql:60` defines `organizers_owner` as `FOR ALL` with a check requiring only `user_id = auth.uid()` and `account_status = 'approved'`.
- **Impact:** An authenticated user can potentially insert their own organizer row with the default approved status, then pass the `has_organizer_permission` owner check and create/publish events without admin review. Frontend hiding does not prevent a direct PostgREST insert.
- **Correction:** Remove applicant `INSERT`/`DELETE` rights on `organizers`. Create the organizer row only inside the permission-checked application review RPC. Use separate narrow owner policies for reading/updating an already-approved organizer; do not let the client set `account_status`.
- **Verification:** In staging, use an ordinary attendee account to attempt an organizer insert and an event insert/update directly through PostgREST. Both must fail. Approve an application through the admin RPC and confirm only then the owner can access event operations.

### D2. Critical — Organizer and attendee table writes bypass reservation/issuance rules

- **Evidence:** Baseline migration `supabase/migrations/001_tiketi_schema.sql:211` allows an attendee to insert an `orders` row if `customer_id = auth.uid()`. No later migration drops `orders_insert_customer`. Migration 092 also gives organizer owners `FOR ALL` policies on orders (`:90`), ticket tiers (`:75`), and tickets (`:105`) through broad permission checks.
- **Impact:** Attendees can create arbitrary order rows without using `create_free_ticket_order`. Organizers with event/check-in permissions can directly insert/update/delete orders, ticket tiers, and tickets, including changing sold counts or issuing ticket rows outside the transaction. These paths can bypass zero-price checks, reservation limits, inventory accounting, and audit expectations. Payment initialization also trusts a pending order’s stored total when payment settings/provider credentials are enabled.
- **Correction:** Revoke direct client DML for orders, order items, tickets, payment attempts, and inventory counters. Expose only narrow, permission-checked RPCs for free reservation, cancellation, and check-in. Grant organizers only the minimum event/tier fields they must edit; do not allow client updates to `sold`, ticket status, QR, order status, or totals.
- **Verification:** Attempt insert/update/delete operations directly as attendee, approved organizer, team member, agent, and admin. Only explicitly approved RPC paths should succeed; compare inventory and order/ticket rows after failures and successes.

### D3. High — Free reservations do not enforce one attendee/event or attendee identity

- **Evidence:** `supabase/migrations/099_free_ticket_checkout_only.sql:23–30` accepts quantities 1–6 and validates only that the supplied holder email has email syntax. It never compares that email/name to the authenticated user and has no existing reservation lookup or unique constraint on attendee/event. It also multiplies requested quantity by `group_size` at lines 56–57.
- **Impact:** One account can reserve repeatedly or reserve multiple/group tickets for an event; a user can put another person’s name/email on their booking. Repeated calls/network retries create new confirmed orders rather than returning the original reservation.
- **Correction:** Enforce quantity one and no group tiers for the MVP; bind the ticket holder to the authenticated account’s verified identity (or explicitly define and validate another allowed identity model); add an idempotency key and database-level uniqueness for one active reservation per account/event.
- **Verification:** Call the RPC directly with quantity 2, a different email, and repeated/concurrent requests. Only one correctly owned reservation/ticket must be issued; retries with the same key must return the same result.

### D4. High — Event capacity is checked in the browser, not in the reservation transaction

- **Evidence:** The organizer wizard calculates aggregate tier capacity against event capacity in `src/pages/OrganizerDashboardPage.tsx`; `create_free_ticket_order` in migration 099 locks and checks only the selected tier’s `sold` and `quantity`. The migration 092 tier policy allows broad organizer updates.
- **Impact:** Direct API writes can make tier totals exceed event capacity or alter `sold`. The reservation function can then issue tickets beyond the event’s configured total capacity even though it prevents overselling one tier when all writes use that function.
- **Correction:** Enforce event-wide capacity and tier limits in a backend transaction. Prevent direct edits to sold counters and ensure tier-capacity edits cannot drop below issued tickets or exceed event capacity.
- **Verification:** On staging, create multiple tiers whose combined inventory exceeds event capacity, change `sold` directly, and issue concurrent reservations across tiers. All over-capacity operations must fail.

### D5. High — Admin role resolution trusts mutable client/profile values

- **Evidence:** `src/context/AuthContext.tsx:59–70` derives client role from a hardcoded email or `user_metadata.role`; `handleNewUser` writes that role to `profiles`. `supabase/migrations/079_secure_public_profiles.sql:40–48` permits a user to update/insert their own profile row without column-level protection for `role`. Earlier `088_application_access_verification.sql:54–72` defines admin status using `profiles.role`; migration 091 replaces this with `platform_administrators`, but also backfills all existing `profiles.role = 'admin'` rows into that trusted table.
- **Impact:** The current client can display the admin area based on user-editable metadata/profile state. If the deployed database is missing migration 091, the older authorization function makes self-editing `role` an escalation path. A profile role self-escalation present when migration 091 runs can also be included in its one-time admin backfill. The source does not establish whether this occurred in the live project.
- **Correction:** Resolve UI authority only from the trusted platform-admin assignment/RPC; remove hardcoded email and user-metadata role grants; block self-updates to `profiles.role` and any organizer approval fields; audit the deployed `platform_administrators` rows against an explicit trusted admin list before launch.
- **Verification:** Confirm final deployed function bodies and RLS. As an attendee, mutate `user_metadata.role` and `profiles.role`, then attempt admin reads and privileged RPCs. All must remain denied. Independently review the resulting admin assignment list.

### D6. High — Paid/agent functionality conflicts with the approved scope

- **Evidence:** The root entry still mounts legacy agent routes (`src/main.tsx`); migrations 093–094 retain assignment/manual-sale functions; migration 098 grants anonymous access to public agent discovery and says authorized agent manual sales remain the supported paid path. `supabase/functions/server/index.tsx` retains payment initialization/status/demo/webhook routes. `OrganizerDashboardPage.tsx` exposes teams, agents, payouts/refunds and permits paid ticket tiers.
- **Impact:** Users with assignments can use manual sales and ticket issuance even though the MVP expressly excludes agents and all paid sales. A direct payment initialization may start a provider charge for a user-owned pending order if settings and provider secrets are enabled; the final payment confirmation stub blocks direct agent-less ticket issuance, but a charge/confirmation mismatch still needs to be ruled out.
- **Correction:** Preserve code/schema but disable the corresponding UI paths, RPC grants, provider initialization, demo routes, public agent discovery, and team permissions for the MVP. Enforce free-only tier creation and reservations on the server. Do not rely on absent navigation or payment settings alone.
- **Verification:** Test direct authenticated RPC/Edge calls for agent assignment, manual sale, payment initialization/status, demo completion, paid ticket issuance, and team functions. All excluded actions must fail while free reservations and organizer/admin operations continue to work.

### D7. High — Organizer event deletion is hard delete without reservation checks

- **Evidence:** `src/pages/OrganizerDashboardPage.tsx:970–975` calls `.from('events').delete()` after only a browser confirmation. The organizer event policy is `FOR ALL` in migration 092. Baseline foreign keys in migration 001 set order/ticket event references to null and cascade-delete ticket tiers.
- **Impact:** An organizer can delete an event that already has reservations. The operation can remove tier rows and detach tickets/orders from event metadata, damaging attendee history and validation data.
- **Correction:** Deny direct event deletes. Add a backend operation that checks for reservations, allows hard deletion only when none exist, and uses a soft-delete/archive field for eligible events with an admin restore path.
- **Verification:** Attempt direct delete with zero and nonzero reservations; the nonzero case must fail and keep all rows intact. Verify soft-deleted events disappear from public discovery while tickets/history remain addressable and restore works for an authorized admin.

### D8. Medium — Public agent discovery reveals data for an excluded feature

- **Evidence:** `supabase/migrations/098_agent_only_mvp_backend_close.sql` grants `get_public_event_ticket_agents` to `anon` and returns agent names/usernames/avatar plus organizer phone/website.
- **Impact:** Any unauthenticated caller can query the agent-contact workflow, which is outside MVP scope and exposes information unrelated to free reservations.
- **Correction:** Revoke anonymous execution and keep the function dormant until the agent phase is approved. Review public organizer contact visibility separately.
- **Verification:** Call the function with the public anon key and confirm it is denied in staging.

### D9. Medium — No rate limiting or reservation idempotency is present

- **Evidence:** The free reservation function has no idempotency key or account/event uniqueness; ticket email sender has no source-level send throttle; no application-level rate-limit function/table was found.
- **Impact:** Automated retries can consume free inventory and repeated ticket-email requests can create abuse/spam. Tier row locking prevents two compliant transactions from overselling one tier, but does not stop repeated bookings.
- **Correction:** Add one-per-account/event uniqueness and idempotency first. Add sensible per-account/IP limits to reservation and email resend paths, with monitoring and operator override.
- **Verification:** Load-test repeated reservation and email requests with valid/invalid sessions and confirm limits preserve inventory and do not disclose whether another user owns a ticket.

## E. Database and Supabase assessment

### Migration ordering

The repository contains duplicate migration version prefixes:

- `010_favorites_notifications.sql` and `010_remove_generated_organizer_names.sql`
- `022_customer_access_policies.sql` and `022_ticket_tier_options.sql`
- `023_sync_customers_from_orders.sql` and `023_ticket_tier_purchase_options.sql`

This makes migration ordering/history ambiguous for standard Supabase migration tooling. Compare repository files with `supabase migration list` for the actual target, then resolve using a reviewed forward plan. Do not rename, replay, mark-applied, or apply migrations based only on source. Migrations 096 and 097 are deliberately under `supabase/postponed`; they are not launch prerequisites for the stated MVP.

### RLS and RPC authorization

- Core tables have RLS enabled in migration 001, with later replacement policies in 079, 088, 091, and 092. This is a substantial authorization framework, but the broad `FOR ALL` policies and remaining attendee insert policy leave the direct-write paths described above.
- `create_free_ticket_order` is a `SECURITY DEFINER` function, requires `auth.uid()`, checks a published/not-ended event, verifies zero price, locks the selected tier with `FOR UPDATE`, creates an order/items/tickets in one database function call, updates the tier’s `sold` counter, and revokes `PUBLIC`/`anon` execution. These are good foundations. It still lacks the approved per-attendee rule, identity binding, idempotency, event-total capacity enforcement, and protection from other direct writes.
- `check_in_ticket` in the later check-in migrations locks the ticket row, requires organizer permission for the event, rejects `used`/`cancelled` tickets and events that are no longer valid, then changes a valid ticket to used. That is a reasonable atomic scan path. Direct organizer ticket DML can still bypass the scan/issuance lifecycle unless policy rights are narrowed.
- Organizer application review uses permission-checked RPCs and writes review/audit records. The direct organizer insert policy undermines the gate around that workflow.
- The latest admin helper in migration 091 uses the trusted `platform_administrators` assignment table. The deployed migration state and current assigned administrators are unknown.

### Edge Functions and environment

- `supabase/config.toml` sets `verify_jwt = false` for the combined `server` Edge Function because webhooks do not carry a Supabase JWT. The inspected user-facing ticket-email and payment routes manually validate the bearer token with Supabase Auth and check ownership/permissions; the payment webhook verifies through its provider adapter. Health routes are public. This configuration therefore needs a route-by-route staging test, not a blanket assumption that the gateway authenticates all routes.
- The Edge Function creates a service-role client from server environment variables. No service-role key was found in application source. The frontend Supabase anon key/project configuration is compiled into the source module; that key is public by design and must be protected by RLS.
- `RESEND_API_KEY`, sender identity, payment provider credentials, Supabase secrets, and auth provider configuration are runtime deployment settings and were not inspected. The email sender has a development fallback sender value; production must set and verify an official sender domain.
- No Supabase connection or live migration query was performed. The repository cannot prove current production schema, data, flags, secrets, bucket policies, auth-provider setup, or Edge Function versions.

### Reservation and ticket integrity

- The free reservation RPC is transactionally useful and serializes inventory updates for a single tier, but repeated account reservations, arbitrary holder identity, group sizes, direct DML, and event-wide capacity are not controlled.
- Ticket QR values use a unique database-generated identifier and are shown to the attendee. Keep QR reads owner-scoped and avoid logging raw ticket QR values.
- Ticket validation has an atomic row lock and a single used transition. Verify repeated/concurrent scans, revoked organizer access, wrong-event scans, cancelled reservations, and ended events in staging.
- Attendee cancellation is absent, so the ticket cancellation status and reservation history are not yet connected to an attendee-controlled cancellation workflow.
- Confirmation UI is present. The current free-checkout handler does not call the ticket email Edge Function; it only refreshes orders and displays success. Notification rows can be generated by SQL triggers, but the attendee router has no notifications screen.

### Storage

- Event covers, profile media, and organizer application branding are public-read buckets. Upload/delete policies scope writes to a user/organizer folder. Review the public application-media bucket as intentionally public branding only; never store certificates there.
- `organizer-verification-documents` is configured private with MIME/size limits and read policies for the applicant/organizer and platform administrator. Admin UI creates 60-second signed preview links. These are good source controls, but access must be verified against the live bucket and storage policies.
- RLS policies for `organizer_applications` and document metadata must be tested for applicant-only reads/writes and administrator review, including attempts to read another applicant’s certificate.

## F. Missing functionality required by the approved MVP

These are missing or incomplete requirements from the supplied MVP only. No future agent, payment, commission, or team feature is recommended here.

1. Server-enforced one-ticket-per-account/event reservation with identity binding, idempotent retries, and event-wide capacity enforcement.
2. Removal of direct order/ticket/inventory writes that bypass the reservation/cancellation/validation RPCs.
3. A safe organizer-approval boundary that cannot be bypassed by inserting an approved organizer row.
4. Reservation cancellation before event start, with atomic ticket invalidation and correct inventory/history handling.
5. Free-ticket email confirmation and attendee-facing in-app notifications (or an explicit product decision to defer one channel).
6. Attendee ticket PDF download.
7. Password recovery, an account deletion request/handling process, and enforcement consistent with the Terms’ 18+ signup statement.
8. Organizer event-cancellation request and admin decision flow.
9. Admin organizer suspension, account deactivation request handling, and soft-delete/restore controls.
10. A database-level free-only ticket configuration for MVP events; the current organizer editor still creates paid ticket categories.
11. Current Terms, Privacy, About, Help Centre, and internal launch documents aligned to the three-role free-reservation MVP, with official legal entity, publication dates, privacy/support contacts, and website details filled in.

## G. Prioritized correction roadmap

| Priority | Task | Dependencies | Relevant files |
|---|---|---|---|
| **P0** | Inspect target Supabase migration history and resolve the duplicate 010/022/023 identifiers without replaying deployed migrations. | Staging access and migration-history export. | `supabase/migrations/010_*`, `022_*`, `023_*`, `supabase/config.toml` |
| **P0** | Close the direct approved-organizer insert path; create organizer rows only in admin review; audit platform-admin assignments and ensure migration 091’s trusted model is live. | Migration history first; explicit list of authorized admins. | migrations 079, 088, 091, 092; `src/context/AuthContext.tsx`; `src/pages/PlatformAdminGovernancePage.tsx` |
| **P0** | Remove attendee/organizer direct writes to orders, items, tickets, ticket sold counts, statuses, and payment fields; replace broad policies with narrow grants/RPCs. | Final live RLS/policy inventory and existing data review. | migrations 001, 079, 092, 098–099; `supabase/functions/server/index.tsx` |
| **P0** | Enforce one free ticket per attendee/event, authenticated identity, no group quantities, idempotency, and event/tier capacity inside the backend transaction. | Decide whether the “one ticket” means one active ticket or one booking record; use staging fixtures. | `supabase/migrations/099_free_ticket_checkout_only.sql`; `attendee-platform/src/app/pages.tsx`; `attendee-platform/src/app/data.tsx` |
| **P0** | Disable all excluded agent, paid-ticket, payment-provider, team, commission, wallet, payout, refund, and reconciliation paths at UI and backend boundaries while preserving code/schema. | Migration state and launch flags/secrets review; no destructive changes. | `src/main.tsx`; `src/pages/AgentDashboardPage.tsx`; `src/pages/AgentTicketPage.tsx`; migrations 093–098; `supabase/functions/server/index.tsx`; `src/pages/OrganizerDashboardPage.tsx` |
| **P0** | Replace event hard delete with an authorized zero-reservation delete and soft-delete/restore model. | Define retained-ticket/history policy and admin restore permission. | `src/pages/OrganizerDashboardPage.tsx`; migrations 001, 092; admin moderation source |
| **P0** | Fix TypeScript toolchain compatibility and all project-wide diagnostics; add a typecheck release script. | Choose and pin a compatible TypeScript/lib target. | `tsconfig.json`; `src/lib/i18n.ts`; `src/components/LocaleContent.tsx`; `src/lib/types.ts` |
| **P0** | Update vulnerable dependencies and lockfile. Full `pnpm audit` reported 7 high, 8 moderate, and 6 low advisories; production-only audit reported 1 moderate and 5 low. | Test Vite/PostCSS upgrades against Figma Make plugins and build. | `package.json`; `pnpm-lock.yaml`; `vite.config.ts` |
| **P1** | Add attendee cancellation RPC/UI and verify used/cancelled/expired ticket states. | P0 write-policy and reservation fixes. | `attendee-platform/src/app/account.tsx`; `attendee-platform/src/app/pages.tsx`; new forward migration after history reconciliation |
| **P1** | Trigger ticket email after reservation, add attendee notification view, and throttle resends. | Production Resend credentials/sender and notification recipient policy. | `attendee-platform/src/app/pages.tsx`; `attendee-platform/src/app/routes.tsx`; `src/lib/ticketEmail.ts`; Edge Function |
| **P1** | Add attendee PDF export, password recovery, and account deletion request handling. | Decide PDF data/signature format, recovery redirect, privacy retention procedure. | `attendee-platform/src/app/account.tsx`; `attendee-platform/src/app/sign-in.tsx`; `attendee-platform/src/app/attendee.tsx`; support backend |
| **P1** | Add organizer cancellation request and admin cancel/suspend/deactivation/restore operations with audit entries. | Admin permission map and retention decisions. | `src/pages/OrganizerDashboardPage.tsx`; `src/pages/PlatformAdminGovernancePage.tsx`; `src/pages/AdminDashboardPage.tsx`; forward migrations |
| **P1** | Enforce free-only event tiers and ensure all organizer reports reflect reservations/tickets rather than arbitrary order rows. | P0 direct-write closure. | `src/pages/OrganizerDashboardPage.tsx`; migration 099 and forward migrations |
| **P1** | Rewrite About/Terms/Privacy/Help and internal launch documents to the approved three-role model; complete legal/support placeholders. | Confirm registered operator, jurisdiction, addresses, official contacts, effective dates, age rule. | `attendee-platform/src/app/pages.tsx`; `attendee-platform/src/app/account.tsx`; `QPASSA_MVP_IMPLEMENTATION_REPORT.md`; `QPASSA_MVP_LAUNCH_PLAN.md` |
| **P2** | Add automated tests for reservation limits, RLS denial cases, cancellation, and duplicate scans; add lint/test scripts. | P0 API contracts and disposable Supabase test project. | `package.json`; `supabase/manual`; test harness configuration |
| **P2** | Review bundle splitting, large legacy CSS/JS, accessibility, and responsive behavior on real target devices. | Excluded routes removed from MVP build or code-split safely. | `src/main.tsx`; `src/index.css`; attendee pages/styles |
| **Future phase** | Reconsider agents, teams, payments, paid refunds, subscriptions, commission, wallets, withdrawals, and reconciliation only after an explicit scope approval. | Separate product, security, financial, and legal approval. | Existing source/migrations retained; no build/deploy activation in this MVP. |

## H. Final launch checklist

### Database and authorization

- [ ] Export and compare the target Supabase migration history with repository files; resolve duplicate migration IDs safely.
- [ ] Verify current RLS, table grants, security-definer function bodies, `EXECUTE` grants, triggers, and storage policies from the database itself.
- [ ] Prove an attendee cannot create an organizer, arbitrary order, ticket, paid payment, or another user’s reservation by direct API/RPC calls.
- [ ] Prove only an approved organizer can access organizer data and only platform-admin assignments grant admin operations.
- [ ] Audit the live platform-admin assignment list against authorized people; remove self-editable role as an authority source.
- [ ] Prove owners cannot directly issue tickets or edit sold/status/payment fields.
- [ ] Prove the server enforces one ticket per attendee/event, holder identity, idempotency, tier capacity, and total event capacity under concurrent requests.
- [ ] Prove event delete is refused when reservations exist and soft-deleted records preserve history.

### Product scope and critical flows

- [ ] Disable agent pages, public agent discovery, agent sale/validation RPCs, teams/custom roles, payment initialization, demo payments, paid tier creation, payout/refund/commission routes, and financial actions on the MVP deployment.
- [ ] Confirm the attendee can discover/search/filter, sign up/sign in, reserve one free ticket, see confirmation, and access the ticket afterward.
- [ ] Confirm ticket cancellation before event start invalidates the QR and maintains correct capacity/history.
- [ ] Confirm valid scans succeed once; used, cancelled, invalid, unauthorized, wrong-event, and ended-event scans are denied.
- [ ] Confirm ticket email and in-app notification behavior or remove those promises from the approved product scope.
- [ ] Confirm organizer application, private certificate upload/review, approval/rejection, approved dashboard access, event publish/edit, capacity, and reports.
- [ ] Confirm admin moderation, organizer suspension, cancellation decisions, and audit records.
- [ ] Confirm password recovery, account deletion request handling, and age policy behavior.

### Quality, operations, and publication

- [ ] Make TypeScript compilation pass; add it to CI/release checks.
- [ ] Address the full dependency audit (7 high, 8 moderate, 6 low in the current lockfile); re-run after updates.
- [ ] Run automated API/RLS/reservation tests against a disposable staging database; do not use production data.
- [ ] Verify production Supabase/Auth/Storage/Edge Function configuration, Resend sender, backup/monitoring, and rate limits.
- [ ] Review mobile/tablet/desktop behavior, keyboard access, focus handling, form errors, contrast, and QR scanning.
- [ ] Fill legal operator, jurisdiction/address, privacy/support contacts, website, and effective dates; remove agent/payment/team promises from user-facing and internal launch content.
- [ ] Keep all excluded features dormant and historical data intact; do not apply destructive migrations as a launch shortcut.

## Technical checks performed

- `pnpm build`: **passed** with Vite 8.0.5; approximately 2,600 modules transformed. Vite warns that the legacy JS chunk is about 1.30 MB minified (about 326 KB gzip) and the legacy CSS chunk about 872 KB minified (about 121 KB gzip).
- `pnpm exec tsc --noEmit --pretty false`: **failed** because `tsconfig.json` specifies `ignoreDeprecations: "6.0"`, which the installed TypeScript 5.9.3 rejects.
- A compatible compiler override proceeded and reported multiple project-wide TypeScript diagnostics, including duplicate translation object keys, ES2020 `String.replaceAll` typing, and `AgentAssignment.can_validate` typing.
- Root `package.json` has no test, lint, or typecheck script. The existing manual SQL test files primarily cover older agent/withdrawal/permission workflows; no free-reservation integration suite is configured. No test suite was claimed as passed.
- `pnpm audit --prod`: **failed** with 6 advisories (1 moderate, 5 low), including active `i18next` and transitive `dompurify` through `jspdf`.
- `pnpm audit`: **failed** with 21 advisories (7 high, 8 moderate, 6 low; no critical). High findings include PostCSS, `nanoid`, `source-map-js`, and Vite/`launch-editor` in the build/development dependency tree. Moderate findings include `i18next`; low findings include transitive DOMPurify through jsPDF. Re-run after lockfile updates.
- No live database, migration deployment, email provider, payment, account, or browser/device checks were performed. No application source or database migration was changed during this audit; this report is the only new deliverable.

## Final launch decision

**No-Go.** The source has meaningful MVP foundations, but the organizer approval gate and ticket issuance/reservation boundary are not secure against direct API writes, and the one-ticket-per-account requirement is not implemented. The product still exposes excluded agent/paid/team/financial features, required attendee/admin workflows are missing, dependency and TypeScript checks fail, and staging behavior remains unverified. Proceed to production only after P0 items pass in a real staging project and the final role-based checklist is signed off.
