> **Historical baseline:** This report predates the latest source remediation. See [QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md](QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md) for the current checks, changes, and release gates.

# QPassa Full Platform — MVP Launch Readiness

**Audit date:** 28 November 2026  
**Recommendation:** No-go for public production launch. Proceed to staging after the release blockers below are addressed.  
**Progress estimate:** **80% of the MVP feature work is present in source; 45% launch readiness is verified.** These are engineering estimates, not a test coverage or user adoption metric.

## Executive summary

The repository contains the main attendee, organizer, ticket-agent, and platform-administrator workflows, and the current Vite production build succeeds. The attendee flow is set up for free ticket reservations, while paid attendee checkout is presented as unavailable.

This audit did not connect to a live Supabase project or inspect a deployed database. It therefore cannot confirm the active migration history, production policies, Edge Function deployment, production credentials, or real-data behavior. The source and build are not enough to call the platform launch-ready.

The most important release gates are: resolve duplicate migration version prefixes against the actual Supabase history; repair the project-wide TypeScript check; align the client’s admin-role fallback with the database’s trusted admin assignment; replace legal placeholders; and run the complete role-based journeys against staging.

## Scope and evidence

Reviewed the repository’s attendee, organizer, agent, and admin source; Supabase migrations and Edge Function routes; launch documents; deployment configuration; and package scripts. Ran `pnpm build` and TypeScript compiler checks.

The project has a configured Supabase project reference in source/configuration, but no staging connection or credentials were available for this audit. No live database reads, migration deployments, payment transactions, or browser-based responsive checks were performed. A successful local build proves that Vite can bundle the source; it does not prove database or production readiness.

## Platform capabilities present in source

- **Attendees:** public event discovery, search/category filtering, event and organizer details, account pages, tickets, and a free-ticket reservation flow backed by the `create_free_ticket_order` database function.
- **Paid attendee checkout:** the attendee interface says paid checkout is unavailable and supports eligible zero-price reservations.
- **Organizers:** organization setup/application, event creation and management, ticket categories/inventory, orders, attendees, reports, team/agent operations, and settings.
- **Platform administrators:** organizer application review and platform governance/management surfaces.
- **Ticket agents:** assignment-based sales and ticket validation workflows remain in the platform source. Their deployed permissions and transaction behavior have not been verified here.
- **Supabase:** frontend and backend integration code and migrations exist. Repository configuration is not evidence that the same schema and policies are deployed remotely.

## Findings that block a public launch

### 1. Migration history needs reconciliation

There are duplicate numeric migration prefixes:

- `010_favorites_notifications.sql` and `010_remove_generated_organizer_names.sql`
- `022_customer_access_policies.sql` and `022_ticket_tier_options.sql`
- `023_sync_customers_from_orders.sql` and `023_ticket_tier_purchase_options.sql`

Resolve these against the real Supabase migration history and the repository’s migration tooling before deploying anything. Do not rename, replay, or mark migrations applied until the staging/production history has been compared. The newer free-checkout and organization setup changes are in migrations 099–101, but their deployed status is unknown.

### 2. TypeScript does not pass

- `pnpm exec tsc --noEmit --pretty false` stops on `tsconfig.json` because `ignoreDeprecations: "6.0"` is not accepted by the installed TypeScript 5.9.3 compiler.
- With a compatible command-line override, compilation proceeds but reports project-wide diagnostics, including duplicate keys in `src/lib/i18n.ts`, an ES2020 `replaceAll` library mismatch, and an `AgentAssignment.can_validate` typing mismatch.
- The current build script is Vite-only and does not run TypeScript checking, so the passing build does not clear these errors.

Make the TypeScript configuration compatible with the pinned toolchain, fix the resulting diagnostics, and add a typecheck release gate.

### 3. Admin role sources need to agree

`src/context/AuthContext.tsx` can resolve a client role from a hardcoded email or `user_metadata.role`. The latest admin model in `supabase/migrations/091_single_platform_admin_model.sql` instead authorizes database operations through the `platform_administrators` table and `is_platform_admin()`.

Make the client’s admin state derive from the trusted database assignment and confirm the final deployed RLS/RPC policies use the same rule. This review found a role-source inconsistency; it did not establish a database privilege bypass.

### 4. Confirm the paid-sales boundary

The public attendee checkout is free-ticket-only, but authenticated payment initialization/status routes and a demo completion route remain in `supabase/functions/server/index.tsx`. The routes perform user/session and order checks, and payment settings/provider configuration gate payment operations. Before launch, verify the deployed settings and credentials cannot enable a public paid flow contrary to the current product policy. Decide whether assigned-agent manual paid sales are in scope for this MVP and document that clearly.

The existing `QPASSA_MVP_IMPLEMENTATION_REPORT.md` and `QPASSA_MVP_LAUNCH_PLAN.md` describe an agent-only attendee purchase journey, which conflicts with the current free self-service reservation flow. Update the launch and support instructions to one approved model.

### 5. Public legal content contains placeholders

The current attendee legal page source still includes placeholders such as `[Publication date]`, `[Full registered legal name]`, `[To be verified]`, `[Official privacy email]`, and `[Official support email]`. Complete and approve these details before publishing the Terms and Privacy Notice. The contact information in the help/privacy responses must match the official monitored support channels.

### 6. Staging and end-to-end evidence is missing

No staging database, role, or browser journey was exercised. Before release, validate at least:

1. Public discovery and event detail data, including events with missing/optional fields.
2. Attendee registration/sign-in, free reservation, ticket issuance, ticket access, and capacity/quantity limits.
3. Organizer setup, application submission, administrator approval/rejection, and approved organizer access.
4. Event creation/editing, ticket inventory, and organizer team permissions.
5. Agent invitation/assignment, authorized sale and validation behavior if agent sales are in scope.
6. Unauthorized role access, direct RPC/API attempts, revoked access, concurrent final-ticket reservations, retries, QR re-scan behavior, and ticket email delivery.
7. The real deployment’s storage permissions for organization documents and public branding/gallery media.

## Other launch work

- **Build/performance:** `pnpm build` passes with Vite 8.0.5 and transforms about 2,600 modules. Vite warns that the legacy JavaScript chunk is about 1.30 MB minified (about 326 KB gzip); the legacy CSS chunk is about 872 KB minified (about 121 KB gzip). Review route splitting and unused legacy assets, then measure on target mobile networks.
- **Operational readiness:** name an owner for support, event cancellation/refund escalation, incident response, monitoring, and backups. Confirm refund handling for any agent-issued tickets before enabling paid agent sales.
- **Responsive/accessibility review:** perform manual phone, tablet, and desktop checks, including keyboard/focus behavior, form errors, contrast, and long organizer/admin tables.
- **Quality automation:** `package.json` currently defines build/preview/development/format scripts but no test, lint, or typecheck script. Add appropriate release checks after the current type errors are resolved.

## Progress estimate

| Area | Estimate | Basis |
|---|---:|---|
| MVP feature implementation in source | 80% | Core attendee, organizer, agent, admin, and free-ticket flows are represented in source. |
| Build and static quality gates | 45% | Production bundling succeeds; project-wide TypeScript checking fails and no automated test/lint scripts are configured. |
| Backend and security verification | 30% | Supabase policies, RPCs, and authenticated routes exist in source; live migration state and staging behavior are unknown. |
| Legal and operating readiness | 40% | Draft policy/help content and workflows exist, but required publication and support details remain placeholders. |
| Staging end-to-end verification | 0% | No staging or browser journey was run in this audit. |

**Overall verified launch readiness: approximately 45%.** The source implementation is substantially further along than the deployment evidence. This percentage should rise only as the listed gates pass in staging and the release configuration is confirmed.

## Release decision

**Current decision: no-go for public production launch.** The source is buildable and ready for a controlled staging pass once migration history and TypeScript blockers are addressed. Approve a public launch only after the migration chain, admin authorization, free/paid sales boundary, legal publication details, and end-to-end staging scenarios are confirmed in the target environment.

## Files reviewed

- `src/context/AuthContext.tsx`
- `attendee-platform/src/app/pages.tsx`
- `attendee-platform/src/app/account.tsx`
- `supabase/migrations/091_single_platform_admin_model.sql`
- `supabase/migrations/098_agent_only_mvp_backend_close.sql`
- `supabase/migrations/099_free_ticket_checkout_only.sql`
- `supabase/migrations/100_organization_contact_details.sql`
- `supabase/migrations/101_organizer_setup_profile_fields.sql`
- `supabase/functions/server/index.tsx`
- `supabase/config.toml`
- `QPASSA_MVP_IMPLEMENTATION_REPORT.md` and `QPASSA_MVP_LAUNCH_PLAN.md` (both dated 22 November 2026; their attendee purchase model needs updating)
