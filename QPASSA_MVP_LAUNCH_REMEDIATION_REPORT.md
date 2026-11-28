# QPassa MVP Launch Remediation Report

**Updated:** 28 November 2026  
**Scope:** attendee self-service free reservations, approved organizer operations, and platform administration.  
**Decision:** **No-go for public launch until the external verification gates below pass.**

## What is now fixed in the workspace

- Organizer access is derived from approved organizer records and trusted platform-admin assignments. Applicants cannot create an approved organizer through client table writes.
- Reservation and ticket records are written through the server-side free reservation function. The flow binds ticket holder identity to the confirmed attendee account, requires one ticket per event/account, serializes retries, enforces tier and event capacity, and supports attendee cancellation before the event starts.
- Ticket tiers are restricted to free single-attendee tickets; client writes to orders and tickets are revoked. Legacy agent, paid-sale, payment, refund, commission, and payout RPC/table access is disabled by the new migration source. Payment/refund settings are forced off for the MVP.
- Organizer events can be archived only when there is no reservation history. Published-event cancellation is submitted for admin review; admins can restore archived events and suspend or restore organizer access with an audit record.
- Account recovery, age attestation, attendee notifications, ticket PDF download, ticket email delivery, and account deletion requests are present in the attendee experience. Account deletion still requires an authorized reviewer to perform the actual deletion or lawful anonymization before marking the request complete.
- Admin views support organizer application review, event-cancellation requests, account-deletion requests, and organizer suspension/restoration.
- Attendee legal/help copy was adjusted to the approved free-reservation scope. Obsolete agent-based launch documents are historical and must not be used as the current operating plan.
- Dependency versions and overrides were updated. The production and full dependency audits are clean.

## Local checks completed

- `pnpm typecheck`: passed.
- `pnpm build`: passed. The attendee entry is split from internal dashboards; the attendee JavaScript bundle is about 250 kB minified (about 74 kB gzip). The legacy dashboard JavaScript is about 1.30 MB minified (about 327 kB gzip) and the legacy CSS about 872 kB minified (about 121 kB gzip), so Vite still reports a large internal bundle.
- `pnpm audit`: no known vulnerabilities.
- No automated test suite or live database test was run.

## Release gates that remain

1. **Reconcile migration history before deployment.** Migration prefixes `010`, `022`, and `023` are duplicated in the repository. Compare the exact remote Supabase migration history before renaming, applying, or marking anything. Migrations `102` and `103` are local proposals and have not been deployed.
2. **Apply and validate the database changes in disposable staging.** Confirm migration syntax against the actual schema, RLS, grants, function ownership/security mode, trigger behavior, storage rules, and current admin assignments. This workspace has no Supabase CLI/connection or staging credentials, so the SQL has not been executed.
3. **Run staging scenarios.** Verify anonymous event discovery; sign-up, email confirmation, Google OAuth, recovery, and logout; one free reservation per attendee/event; retry, concurrent last-ticket, capacity and cancellation behavior; QR scan/re-scan; ticket email and notifications; organizer application and approval; event create/edit/cancellation; admin review/suspension; and direct API denials for excluded features.
4. **Confirm production configuration.** Set and verify Supabase Auth redirect URLs, storage policies, deployed Edge Functions, email sender/domain, secrets, rate limits, backups, monitoring, and support ownership. The local build does not verify these production settings.
5. **Complete legal publication details.** The Privacy Notice and Terms still contain publication-date and legal-operator/contact placeholders. Replace them with approved registered entity, jurisdiction/address, monitored privacy/support contacts, and publication date. No legal identity or contact details were invented here.
6. **Complete human operations and QA.** Define the account-deletion/anonymization procedure and retention review. Perform phone, tablet, desktop, keyboard/focus, contrast, and ticket-scanner checks against staging.

## Readiness status

The source-level changes for the findings that can be addressed in this checkout are implemented, and static quality checks pass. That does **not** make the live platform 100% launch-ready: the migrations are not deployed or database-validated, the real environment is unverified, legal publication data is incomplete, and role-based staging journeys have not been exercised. The public launch decision remains **no-go** until all six release gates are documented as passed.

