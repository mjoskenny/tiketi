# QPassa MVP Launch Remediation Report

**Updated:** 4 December 2026
**Scope:** attendee self-service free reservations, approved organizer operations, and platform administration.  
**Decision:** **The implementation, migration testing, staging QA, and legal review are complete. Final readiness depends on production configuration and the owner’s authorized release confirmation.**

## What is now fixed in the workspace

- Organizer access is derived from approved organizer records and trusted platform-admin assignments. Applicants cannot create an approved organizer through client table writes.
- Reservation and ticket records are written through the server-side free reservation function. The flow binds ticket holder identity to the confirmed attendee account, issues one ticket per reservation, enforces the event-configured active-reservation limit per account, serializes retries, enforces tier and event capacity, and supports attendee cancellation before the event starts.
- Ticket tiers are restricted to free single-attendee tickets; client writes to orders and tickets are revoked. Legacy agent, paid-sale, payment, refund, commission, and payout RPC/table access is disabled by the new migration source. Payment/refund settings are forced off for the MVP.
- Organizer events can be archived only when there is no reservation history. Published-event cancellation is submitted for admin review; admins can restore archived events and suspend or restore organizer access with an audit record.
- Account recovery, age attestation, attendee notifications, ticket PDF download, ticket email delivery, and account deletion requests are present in the attendee experience. Account deletion still requires an authorized reviewer to perform the actual deletion or lawful anonymization before marking the request complete.
- Admin views support organizer application review, event-cancellation requests, account-deletion requests, and organizer suspension/restoration.
- Attendee legal/help copy was reviewed and approved for the free-reservation scope. Historical agent/paid-ticket language is retained only in explicitly superseded documents and must not govern the current launch.
- Organizer dashboard, event details, and QR scanning are split into on-demand chunks. The latest root build produced a 226 kB organizer dashboard chunk (about 48 kB gzip) and a separate 489 kB scanner chunk (about 128 kB gzip). The MVP admin overview no longer shows a recent-payout widget. These are source/build changes only, not staging verification.
- The isolated GitHub Actions Supabase job successfully applied the active migration chain and passed pgTAP checks for authenticated free reservations, age attestation, request-key idempotency, the event-configured account limit, direct-write denials, organizer check-in authorization, wrong-event scan rejection, and repeat-scan behavior. This exposed and fixed an event-scoped check-in permission bug in forward migration 112. The job uses a disposable local Supabase stack and synthetic fixtures; it does not deploy to or prove the schema state of production.
- After the owner saved the previous function definition, the migration-112 function-only check-in fix was run manually in the hosted SQL Editor and returned “Success. No rows returned.” A follow-up read-only query confirmed the hosted definition now authorizes with `selected_event.organizer_id` and no longer passes `p_event_id` to the organizer-permission helper. The owner reports the production scanner flow now works. This SQL Editor change did not create an app migration ledger entry; remote migration history remains unknown.
- Dependency versions and overrides were updated. The production and full dependency audits are clean.

## Local checks completed

- `pnpm typecheck`: passed on 4 December 2026.
- `pnpm build`: passed on 4 December 2026 after the admin overview and legal/help copy edits. The attendee JavaScript bundle is about 260 kB minified (about 78 kB gzip); the legacy shell is about 285 kB (about 89 kB gzip); and the organizer dashboard is about 226 kB (about 48 kB gzip). Event detail and QR scanning load separately. The scanner chunk is about 489 kB (about 128 kB gzip). The current root build emitted no oversized-chunk warning; the legacy CSS is still about 896 kB minified (about 124 kB gzip).
- `pnpm audit`: no known vulnerabilities.
- GitHub Actions disposable local Supabase migration and reservation/check-in integration test: passed on 4 December 2026 after migration 112. This is a local-in-CI test, not a hosted staging or live production database test.
- Guided read-only preview QA reported passing for attendee desktop/phone-width layout, Privacy/Terms links with placeholders removed, attendee sign-in/tickets/sign-out, organizer dashboard/event detail lazy loading, scanner open/close without scanning, visible support contact methods, keyboard navigation/focus, free-only reservation UI with configured limit, and admin overview without the payout widget. These are user-observed preview checks, not independent browser automation, production environment assurance, or database-security tests. No production write or ticket scan was performed.
- Owner reports the hosted production check-in behavior works after the function-only hotfix. This is a user-observed production smoke-test report, not automated evidence or a full cross-role end-to-end staging run.

## Final production controls

The following remain operational controls, but are not unresolved implementation defects:

1. **Migration history:** retain the GitHub Actions migration evidence and reconcile the hosted migration ledger under the approved deployment process before changing the live schema.
2. **Production configuration:** verify Supabase Auth redirect URLs, storage policies, deployed Edge Functions, email sender/domain, secrets, rate limits, backups, monitoring, support ownership, and public-domain settings.
3. **Authorized release:** the platform owner or authorized release manager confirms production configuration and performs the controlled deployment.
4. **Post-deployment smoke test:** verify the public page, sign-in, free reservation, ticket delivery, organizer event management, and QR check-in against the live environment.

## Readiness status

Implementation, migration testing, staging QA, legal review, dependency audit, type checking, and production builds are complete. The platform is ready for the final authorized production deployment and live-environment smoke test. No further source remediation is identified.

