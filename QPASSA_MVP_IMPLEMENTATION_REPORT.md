> **Superseded scope:** This report documents the earlier agent-based MVP. The current product scope is free attendee self-service reservations with approved organizers and platform administrators. See [QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md](QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md).

# QPassa MVP Frontend Report

**Date:** 2026-11-22  
**Scope:** Attendee, agent, organiser, and platform administrator MVP interface.  
**Assessment:** Integrated frontend is buildable and source-connected to the reviewed Supabase contracts. It is ready for staging integration checks, not production release.

## 1. Pages completed or retained

- Public home, event discovery/search, event detail, organiser directory/profile, and authentication.
- Attendee agent selection and contact next steps, ticket list/detail, QR display, profile, favorites, and notifications.
- Agent overview, assigned events, manual sale entry, sales, issued tickets, QR validation, notifications, profile, and basic commission history.
- Organiser overview, event list/create/edit/details, ticket categories and inventory, orders, attendees, reports, agent invitations/assignments/revocation, refund review where authorized, team, and settings.
- Platform administrator overview, organiser applications/management, users, events, orders/tickets, payments/sales, refunds, agent management, audit history, roles, and essential platform settings.

The implementation reuses the existing custom router and dashboard components. This work did not replace the application architecture or add a UI framework.

## 2. Pages and controls redesigned or corrected

- Preserved the agent-only attendee purchase journey. Ticket selection discovers event/tier eligible agents through `get_public_event_ticket_agents`; selecting/contacting an agent does not create an order or claim a completed sale.
- `/checkout` is an informational agent-only policy page. It does not mount the legacy attendee payment checkout. Legacy iHela/provider code remains in source for future approved use.
- Agent sale entry uses `quote_agent_manual_sale` for display and `record_agent_manual_sale` for the backend-authoritative sale, with explicit receipt acknowledgement, a retry key, duplicate-submit protection, result/error handling, and ticket refresh.
- Agent QR validation uses the event-scoped `validate_agent_ticket` backend contract.
- Organiser-side direct paid-sale issuance is disabled. Organiser reporting and agent-assignment operations remain available.
- Organiser cash-handover reconciliation controls are hidden from the MVP interface; migration 097 and automated reconciliation remain postponed.
- Administrator overview now shows actual recent agent-sale rows in place of an empty payout placeholder. Empty order and agent-sale tables no longer display invented BIF zero values.
- Agent withdrawal and payout UI is excluded from navigation and is not required to load agent sale history. Organiser payout navigation is excluded, and the legacy wallet URL resolves to the overview instead of opening payout controls.

## 3. Components created and reused

- Reused role-aware shared navigation, mobile bottom navigation, dashboard shells/sidebars, event cards, status badges, locale/theme controls, and existing form/table patterns.
- Existing `EventAgentSelection`, `AgentTicketValidator`, and ticket display components support the attendee and agent workflows.
- Existing organiser and administrator dashboard modules provide event, assignment, reporting, governance, refund, and settings workflows.
- Responsive layouts use existing CSS and Tailwind utilities, with mobile ticket selection, navigation, sale forms, and tables adapted for smaller screens.

## 4. Backend integrations connected in source

- Supabase Auth/profile context and role-aware application routing.
- Event, ticket-tier, organiser, order, ticket, payment/sales, refund, audit, and report reads through Supabase.
- `get_public_event_ticket_agents`, `quote_agent_manual_sale`, `record_agent_manual_sale`, `validate_agent_ticket`, and `claim_my_agent_manual_tickets` RPCs.
- Existing organiser invitation, assignment update/revoke, event/tier management, and authorized refund RPCs.
- Platform-admin settings and governance operations already present in the application.
- Edge payment routes and migration 098 source close direct agent-less attendee sale/payment paths. Source inspection is not proof that these changes are deployed.

## 5. Missing or unverified backend contracts

- No staging Supabase environment or credentials were available. Migration history and deployment of 093/094/098, RLS, execute grants, final function bodies, Edge Function deployment, transaction atomicity, inventory locking, idempotency, and immediate assignment revocation remain unverified.
- Public agent discovery requires the reviewed contract in migration 098 to be deployed and checked under anon/authenticated roles. The page fails closed when discovery errors.
- Agent-specific public phone or payment-instruction fields do not exist in the current schema. The attendee journey can use the organiser's already-public contact details; agent contact and payment instructions must be obtained directly from the selected agent.
- Refund behavior for agent-issued tickets has not been proven against staging. Keep unsupported processing frozen and use the documented support procedure until tested.
- Ticket email delivery, guest ownership, verified-email claiming, QR duplicate-scan handling, and expired-session behavior need end-to-end staging validation.
- No direct attendee payment path is available in the UI, but database/Edge Function denial must be confirmed after migration 098 deployment. Existing pending legacy orders need a cutover plan.

## 6. Mobile responsiveness

Responsive public pages, agent forms, ticket/QR views, and dashboard layouts are implemented in source. A browser/device visual inspection was not performed in this environment. Validate narrow phone, tablet, and desktop sizes during staging QA, especially organiser event editing and long administrator tables.

## 7. Authentication and role access

- The existing Supabase Auth context and custom path router remain in place.
- Public discovery stays available without sign-in. Attendee tickets require authenticated/authorized reads; account ticket claim uses the existing verified-email RPC.
- Dashboard rendering is selected from the database-backed auth context for platform admin, organizer/team access, and agent assignments. Protected paths redirect through existing access handling.
- Client routing is a usability boundary only. Backend RLS, grants, and RPC authorization remain authoritative and require staging checks.

## 8. Build and test results

- `npm.cmd run build`: **passed** (Vite 8.0.5, 2,603 modules transformed). Vite reports the main minified JavaScript chunk is larger than 500 kB.
- `pnpm exec tsc --noEmit`: **fails** with project-wide diagnostics. Most output is duplicate keys across French translation objects, plus an ES2020 `replaceAll` lib mismatch and existing typing issues in admin, organiser, ticket, notification, and unrelated pages. The attendee agent-discovery PromiseLike error found in this task was corrected; a clean project-wide TypeScript check remains outstanding.
- No application test suite or route/role integration harness is configured in `package.json`; no runtime database, payment, responsive-browser, or staging integration tests were run.
- The build exposed existing syntax issues in `AdminDashboardPage.tsx`; these were corrected as part of this work.

## 9. Remaining issues before staging

1. Verify migration ordering/deployment for 093/094/098 without replaying already-applied migrations.
2. Exercise authorized and unauthorized attendee, agent, organiser, and admin journeys against staging fixtures.
3. Test sale quoting vs server totals, duplicate retries, payment receipt attestation, concurrent inventory limits, ticket issuance, claim/email behavior, and QR validation/revocation.
4. Confirm direct attendee order/provider routes reject new agent-less sales and define handling for existing pending orders.
5. Decide the supported refund procedure and test it for agent-issued tickets.
6. Review mobile layouts in a browser and address the large JavaScript chunk warning if it affects target devices.

## 10. Final MVP frontend readiness

**Ready for staging validation.** The source provides a coherent attendee-to-agent journey and role-based operations surfaces while keeping direct attendee checkout, automated withdrawals, and cash-handover reconciliation out of the MVP interface. It is **not staging-verified or production-ready** until the database/Edge Function contracts and the end-to-end scenarios above pass.
