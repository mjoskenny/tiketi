> **Superseded scope:** This is a historical agent-based plan and must not be used for the current MVP. The current scope is free attendee self-service reservations with approved organizers and platform administrators. See [QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md](QPASSA_MVP_LAUNCH_REMEDIATION_REPORT.md).

# QPassa Agent-Based MVP Launch Plan

**Audit date:** 2026-11-22  
**Scope:** Agent-only ticket sales, attendee discovery and agent connection, organiser event operations, ticket access/check-in, platform oversight, and migration dependencies 093–097.  
**Database status:** Static source review only. No Supabase connection, migration, database query, staging transaction, or production-data operation was performed. Repository source does not establish which migrations are deployed.

## 1. Corrected business model and launch decision

QPassa is an agent-based ticketing platform. The authorised agent assigned to an event is the seller of record and receives the attendee's cash or mobile-money payment directly. The agent records the sale and explicitly confirms receipt. Only a trusted backend operation may then confirm the order and issue tickets.

The public attendee product is for discovering events, reviewing ticket categories/prices/availability, selecting tickets, connecting with an authorised event agent, and accessing issued tickets. It is **not** a direct attendee checkout/payment product for this MVP.

Release invariants:

- Every paid ticket sale is tied to one active, event-specific assignment with `can_sell = true` and valid assignment dates.
- Attendees cannot create/confirm a paid order, confirm payment, or issue a ticket themselves. Hiding a button is not a security boundary; server RPC grants and authorization must enforce this too.
- The agent explicitly attests to actual cash/mobile-money receipt. Backend validation independently checks the assignment, event/tier, server-calculated amount, inventory, customer details, and idempotency before atomically saving the sale/payment and issuing tickets.
- Revocation blocks new sales immediately after it commits; historical orders, payments, commissions and tickets remain intact.
- Preserve the iHela integration, existing payment schema/records, and migrations for future use, but do not expose iHela or other direct attendee payment as an alternative sale path.
- Do not apply migration 096, create false payout/withdrawal ledger entries, or make withdrawals, commission recovery, or cash-handover reconciliation launch dependencies.

**Launch recommendation:** proceed only after the agent sale path and the public attendee-to-agent journey are complete and the staging gates in this plan pass. The current public event page leads into direct checkout and does not display assigned agents, so the current attendee purchase flow is not compliant with the corrected model.

## 2. Source-verified existing functionality

“Exists in source” means code or a migration definition was found; it is not proof of deployment or runtime correctness. Verify the actual migration history, final function bodies, grants and RLS in disposable staging.

| Area | Existing source | Current assessment |
|---|---|---|
| Public event discovery/details and ticket-tier display | `src/pages/EventsPage.tsx`, `src/pages/EventDetailPage.tsx` | Keep. Ticket selection exists; currently proceeds to attendee checkout rather than agent selection. |
| Account registration and email verification | `src/pages/AuthPage.tsx`, `src/lib/supabase.ts` | Keep and stage-test. Agent invitation acceptance requires verified identity in migration 093. |
| Agent invitation/assignment management | `OrganizerDashboardPage.tsx`; migrations 032 and 093 | Invitation and assignment UI/RPC source exists, including event/tier permissions, invitation acceptance/revocation, assignment updates, and access audit. Deployment and immediate revoke behavior are unverified. |
| Agent dashboard and manual sale form | `src/pages/AgentDashboardPage.tsx` | Assignment/tier selection, quote, customer details, cash/mobile-money choice, payment-received checkbox, retry key, sale RPC call, sales view and ticket visibility exist. It also loads withdrawal data and calls commission-release logic, which must not be a launch prerequisite. |
| Server quote/manual sale | `quote_agent_manual_sale` and `record_agent_manual_sale` in migration 094 | Source implements backend price quote and a transaction that validates an active `can_sell` assignment, approved/published event, assigned tier, limits, payment receipt assertion and customer details; writes the order, sale and succeeded manual payment attempt; increments inventory and issues tickets; and uses an idempotency key. Must verify final deployed body, grants, transaction behavior, fee policy and constraints in staging. |
| Agent tickets and buyer account claiming | `src/pages/AgentTicketPage.tsx`, `src/pages/MyTicketsPage.tsx`; migration 094 | Issued-ticket UI, email delivery, My Tickets and a verified-email order-claim RPC exist in source. Verify guest delivery, ownership claim, email matching and RLS. |
| Agent QR validation | `src/components/AgentTicketValidator.tsx`; migration 093 `validate_agent_ticket` | Source supports event-scoped validation with an explicit `can_validate` grant and validation audit. Verify that only intended agents can scan and that revocation takes effect. |
| Organiser event/tier operations and reporting | `src/pages/OrganizerDashboardPage.tsx`, `src/pages/OrganizerEventViewPage.tsx` | Event management, inventory, attendee reporting, agent assignment and basic paid-sale/commission visibility exist. Organiser-side “record transaction and issue tickets” also exists and can bypass agent-only sales; remove/disable that path for paid sales. |
| Organiser application, approval and platform administration | `OrganizerSetupPage.tsx`, admin/governance pages and migrations 088–092 | Existing modules should be retained, subject to staging verification. Audit admin queries for references to payout-attempt tables that do not exist before 096. |
| Basic commission | Existing `agent_sales`, `commissions`, `commission_ledger` and confirmation trigger in migrations 032/093 | Keep calculation and read-only sales visibility if final trigger behavior is verified. Do not equate commission records with payout evidence. |
| iHela direct checkout | `src/pages/CheckoutPage.tsx`, `MyTicketsPage.tsx`, server payment Edge Function | Existing attendee path is not an MVP sales path. Preserve implementation and existing records, but remove it from attendee navigation/checkout and block new non-agent sales at the server boundary. |

Known unverified items include live migration ordering, RLS/grants, final RPC definitions, function owner/security mode, Edge Function authorization, existing pending orders, inventory contention, webhook/status behavior, email delivery and duplicate issuance.

## 3. Missing work and release blockers

### Attendee journey

- **MVP Implementation 01 status (source changes only; no database was accessed):** event-detail ticket quantity/category selection now leads to a per-event, per-tier agent-selection panel; `/checkout` is an agent-only informational screen, including stale/deep links. No order or payment is created from this attendee view. The public agent discovery SQL draft is `supabase/manual/agent_public_event_sales_discovery.sql`; it has not been applied or run. The UI calls that RPC and fails closed if it is missing or unavailable.
- No existing public, privacy-safe event-agent listing contract was found. The new draft returns only the agent assignment identifier needed for selection, public profile name/username/avatar, and the event organiser’s public phone/website. It filters by event publication/approval, active in-date `can_sell` assignment, selected tier permission, available inventory for the requested quantity, and enabled sales. It does not expose agent phone/email, invitation data, assignment limits, commission, or unrelated-event assignments.
- The contact step directs the attendee to the event organiser’s already-public phone/website and asks them to identify the selected agent. There is no agent-specific public phone or payment-instructions field in the current schema; the agent must provide the payment method and instructions directly. If no public organizer contact exists, the UI says the attendee cannot be connected and does not offer direct payment.
- The existing manual-sale RPC handles a single paid ticket category per sale. The attendee UI therefore keeps one category selected at a time, accounts for group-size inventory, and does not offer zero-price categories that the existing agent RPC rejects. The RPC only records a completed sale after the agent confirms receipt; it does not create an attendee-visible pending order.
- Attendees can browse and contact agents without signing in. The existing verified-email claim flow and My Tickets page remain the route to tickets after the agent sale has actually been recorded and issued. The page makes no pending-order, payment-confirmed, or ticket-issued claim based merely on agent selection/contact.
- Remaining: deploy/review the discovery contract in staging, verify its effective grants and output under anon/authenticated roles, and confirm public contact/payment-instruction policy. Direct checkout has been removed from the React route, but backend/RPC/Edge Function paths for agent-less orders and provider payments have not been disabled by this milestone and remain a launch blocker.
- Preserve account registration/email verification and ticket access. Explain how an attendee gets tickets after the agent records a sale; for non-account buyers, validate the existing email delivery and verified-email claim flow.
- Direct `/checkout` URLs and stale client state must not make a direct attendee sale possible. Route handling is UX only; database/Edge Function authorization is authoritative.

### Agent, organiser and platform operations

- Confirm whether the current migration chain contains the final 093/094 definitions and whether dependencies/grants are present. Do not assume the functions visible in source are live.
- Remove/disable the organiser-created paid-sale/issuance action (`record_organizer_ticket_sale`) for this MVP. Organisers still manage events, tiers, assignments and reports; they do not bypass the assigned-agent sales channel.
- Agent dashboard currently calls `release_matured_agent_commissions` while loading and queries withdrawal tables/attempts. Withdrawals and payout attempts must not prevent core agent sales/history from loading. Hide/freeze wallet and withdrawal actions and remove their hard data-loading dependency, while retaining historical records.
- Review Admin dashboard queries for `agent_withdrawal_payout_attempts`; because migration 096 is unapplied, a query against that absent table may reject a combined dashboard load. Payout visibility is not required for this MVP.
- Review organiser cash-handover reconciliation controls and migration 097 references. Keep them out of the launch path; do not treat an agent's receipt attestation as proof that the organiser received a cash handover.
- Ensure status, event publication, ticket tier, contact instructions and permission changes are reflected in agent/attendee views without stale cached grants. Database authorization must re-check every sale.

### Direct-sales and payment closure

- Disable attendee paid iHela/mobile-money/card/demo checkout in the UI and prevent new direct attendee payment initialization/server confirmation for orders without an authorised agent assignment.
- Review the final grants and bodies for `create_ticket_order`, `create_pending_ticket_order`, `complete_test_ticket_order`, `confirm_paid_ticket_order`, organiser/manual-sale RPCs, and Edge Function payment routes. Revoke/restrict client paths that can create a paid direct order or mark it paid. Keep only a deliberately approved non-sale/complimentary path if one is explicitly specified and secured; no attendee free-checkout path is part of the agent sale flow by default.
- Before server restrictions, identify and safely resolve in-flight legitimate orders in staging and define a production cutover for any existing pending orders. Do not delete, rewrite or strand existing payment records.
- Preserve iHela code, configuration support, provider schema and existing records for a separately approved future product path. No new iHela attendee checkout is allowed during this MVP.

## 4. Required database contract and authorization

Use the existing order, order-item, payment-attempt, ticket, agent-sale and commission structures. Do not create a parallel order/payment ledger.

1. **Agent discovery:** a source-only draft now exists at `supabase/manual/agent_public_event_sales_discovery.sql`. It is a narrow read-only RPC using `public_profiles`, active/current `can_sell` assignments, an approved organiser's published event, tier permission, current inventory, and the platform sales switch. It returns no agent private contact data. It must be reviewed and verified in disposable staging; no migration or database operation was performed. Agent-specific public payment instructions remain a product/schema decision; current UI uses only the organiser's existing public phone/website as a contact route.
2. **Invitation and assignment lifecycle:** retain reviewed 093 RPCs (`create_agent_invitation`, token acceptance/response, `revoke_agent_invitation`, `assign_agent_to_event`, `update_agent_assignment`) and their checked grants. Verify organizer owner/active member permission, email verification, single-use/expiry behavior, event/tier ownership, and an audit record. Never accept a client-supplied agent identity as authorization.
3. **Quote:** `quote_agent_manual_sale` is advisory only. Treat the quoted price as display data; repeat every price/fee/policy calculation inside the sale transaction.
4. **Record sale:** `record_agent_manual_sale` must derive `auth.uid()` as seller and recheck all of: active assignment belonging to caller; `can_sell`; start/end time; event/organiser relationship, approval, publication and sale window; selected tier belongs to that event and assignment; tier expiry, group size, order and agent limits; platform sale pause; buyer name/email/phone; allowed `cash`/`mobile_money`; and `p_payment_received = true`.
5. **Amount/payment evidence:** compute item amount, fee, total and currency from current server-side tier/settings, not client inputs. Record responsible agent, assignment, event, category, quantity, amount/currency, method, timestamp, buyer, and optional mobile-money reference in the existing order/sale/payment-attempt/audit structures. A reference is not proof by itself; the agent's explicit receipt attestation is the operational confirmation. Completed payment attempts and orders are not client-editable.
6. **Atomic issue/idempotency:** in the same database transaction, record the confirmed order and manual payment, create exactly the expected ticket rows (including group-size semantics), increment tier sold count once, record the agent sale and basic commission once, and append essential audit data. Stable request keys return the original result only for an identical request; key reuse with changed sale data fails.
7. **RLS/grants:** clients get only scoped reads and execute rights to reviewed RPCs. No attendee/agent/organiser client gets direct writes to payment attempts, confirmed orders, tickets, commissions, or audit rows. Service-role/provider paths must not be a back door for new agent-less attendee sales.
8. **Ticket access/claim:** preserve customer ownership for an already-verified matching email where supported. Otherwise allow only the confirmed manual sale's buyer to claim after verifying the same email. Test agent visibility separately from attendee ownership; revoking an assignment must not erase the buyer's issued ticket.
9. **Check-in:** validation requires an active in-date assignment for the exact event and `can_validate = true`; it atomically transitions a valid ticket once and audits valid/used/invalid/wrong-event/ineligible outcomes. Selling permission alone must not grant validation.

## 5. Agent assignment and revocation behavior

- An organiser-approved account with agent-management permission invites an agent to a specific event and optionally specified ticket tiers. Invitation activation requires the intended verified email/account; `can_sell` and `can_validate` are separate explicit permissions.
- Public discovery lists only agents who can currently sell. An agent who is inactive, pending, paused, revoked, outside assignment dates, or not `can_sell` is never presented as available.
- Each sale RPC re-reads and locks the relevant assignment and checks its current state. Revocation/update must serialize with sale attempts: once revocation commits, subsequent attempts fail, including stale browser sessions and direct RPC calls.
- Revocation affects new sales and validation immediately, but preserves sales, commissions, issued tickets, history and audit. Do not delete an agent or assignment to revoke access.
- Validate organizer/team authorization and audit trails for invitation create/resend, accept/decline, assignment permission/tier/date/rate changes, revocation and membership deactivation. Ensure only the owning organiser (or explicitly permitted active team member) can manage the assignment.

## 6. Ticket inventory, sales reporting and commission

- The manual sale transaction must lock the selected ticket tier, verify remaining stock including group-size ticket count, enforce configured order/assignment limits, create tickets, and increment `sold` atomically. Parallel sales for the last available ticket must yield one success, not oversell.
- Ticket issuance is gated on backend-authorised agent confirmation, not attendee input, payment-reference text, UI state, email delivery, or a quote. If the operation fails, order/payment/tickets/inventory/commission must roll back together.
- Keep basic agent/organiser/admin reports: confirmed sale count, tickets sold, gross amount, method, event/tier/agent, sale timestamp, and commission calculated using the saved rate/amount snapshot. Separate pending/failed/refunded states from confirmed sales. Restrict buyer personal data to authorized scopes.
- Keep commission calculation and visibility only to the extent already needed by the sale trigger and current business rules. Never label unpaid commissions “paid”; never write payout/withdrawal ledger entries without real manual payout evidence.
- Define refund handling for agent-issued tickets before launch. The 095 partial-refund commission handler is not automatically part of the MVP; its behavior and existing data backfill require separate review. Do not silently process a refund that leaves ticket validity, order state or commission balances inconsistent. If no safe tested agent-sale refund route is available, freeze that route for the pilot and use a documented administrator support procedure until approved.

## 7. Migration/deployment dependency decision (093–097)

No migrations are applied by this plan. First compare repository migration files with the actual staging migration history and inspect final database objects. Apply only through the normal reviewed migration process, in order, on a disposable staging copy.

| Migration | Source dependency/effect | MVP decision |
|---|---|---|
| 093 — `phase4_agent_management_validation` | Builds on prior core agent, organizer/team, event, order/ticket, permission and audit schema (including the 088–092 governance layer used by its helpers). Adds `can_sell`/`can_validate`, invitation/assignment metadata, retry/snapshot and audit fields, revocation behavior, scoped RLS/grants, invitation/assignment/validation RPCs, and replaces the test completion RPC to restrict it to legitimate free orders. It also contains broader commission/withdrawal-related behavior. It backfills invitation email and awaiting-sale commission snapshots. | Required source candidate for the modern assignment and access-control path, but **not** safe to apply in isolation or based only on this summary. Verify every dependency, DDL/DML effect, final grants, replacement function and trigger; review the broader commission/withdrawal changes. Confirm this exact or a reviewed equivalent is in staging before enabling agent UI. |
| 094 — `phase5_manual_agent_sales` | Explicitly depends on 093 and requires verified prior order/payment/ticket structures (migration comment says review 088–093). Adds/ensures payment-attempt/order payment fields, manual sale quote/record functions, payment immutability grants, customer ticket claiming, plus cash-handover/reconciliation schema and behavior. It reuses existing orders, transactions, tickets, sales and commissions. | Required candidate for the current manual cash/mobile-money sale implementation. Review all compatibility bootstrap changes and grants; stage-test both required sales and dormant optional cash-handover objects. Do not assume adding this file alone safely establishes its dependencies. |
| 095 — `refund_aware_agent_commissions` | Depends on 060, 066, 090, 093 and 094. Adds refund/commission ledger fields and changes refund/commission triggers; includes a `DO` block that processes historical processed agent refunds through the new helper and may append reversal ledger rows. | Not a prerequisite for recording ordinary agent sales. Postpone unless the approved refund policy requires it. If needed, separately audit historical refund/ticket/commission data and its writes in disposable staging and test against existing refunds before approval. Do not use it as an unreviewed deployment convenience. |
| 096 — `agent_withdrawal_lifecycle` | Advanced payout-attempt lifecycle. Its preflight intentionally aborts if legacy paid/processing withdrawals or malformed withdrawal ledger entries need reconciliation; adds payout tables, triggers, locks and RPC changes. | **Remain unapplied.** No automated withdrawals or payout attempts in this MVP. Preserve old records; do not invent payout evidence or balancing ledger entries. |
| 097 — `fix_agent_cash_reconciliation_event_id_ambiguity` | Corrects the reconciliation RPC introduced with 094 cash-handover work and depends on those objects. | Postpone with advanced cash-handover reconciliation; not needed to record a sale or issue its ticket. |

Additional dependency rules:

- Migration filenames/source are not proof of live status. Capture migration history, exact final definitions, ownership/security mode, `EXECUTE` grants, table grants, RLS policies, indexes, constraints and triggers in staging.
- Establish whether 093/094 are already applied before deciding any deployment action. Do not replay them, mark them applied manually, cherry-pick later migrations, or modify production data to force readiness.
- Review dependencies on 088–092 and earlier foundations by inspecting referenced tables, columns, permission helpers, triggers and function signatures; resolve skipped/alternate branches before staging.
- Preserve existing payment/order/ticket records and the iHela provider code/schema. Do not delete, rewrite, fabricate, or reconcile production financial history as part of this scope.

## 8. Required staging tests and release gates

Use isolated staging with test accounts, a disposable database snapshot and synthetic events. Run negative authorization tests through both UI and direct authenticated RPC/PostgREST calls.

### Migration and authorization

- Verify dependency order and resulting SQL definitions for the functions listed in sections 4 and 7; verify least-privilege `EXECUTE`, table grants, RLS and trigger behavior.
- Non-agent attendee cannot create a paid direct order, start direct iHela/card/demo payment, mark any order paid, insert/update a payment attempt, or issue tickets, including via stale/deep links and direct RPC calls.
- An agent cannot sell another agent's event/tier, a draft/unapproved/ended event, an unassigned tier, or sell without `can_sell`, outside assignment dates, after revoke, or above quantity/agent limits.
- An organiser/team member without agent-management permission cannot invite, assign, change, or revoke agents; a permitted organiser can only manage their own organisation's events.
- Agent without `can_validate` cannot scan; a validator cannot scan a different event; revocation blocks new validations. Duplicate scans return already-used.
- Direct client writes to completed orders, tickets, payment attempts, commissions and audit records are denied. Existing customer ticket ownership is not exposed to other attendees or agents.

### Sale, payment record, inventory and tickets

- Quote mismatch/client-submitted price is ignored; the sale uses current server tier/fee settings. Verify buyer, tier, quantity, currency, method and amount persist consistently across order, order item, agent sale, payment attempt, transaction/audit and ticket rows.
- Reject missing/false payment receipt confirmation, invalid buyer data, unsupported payment method, mismatched mobile-money reference rules, stale assignment, expired tier and platform sale pause.
- Agent-confirmed cash and mobile-money sales each record exactly one immutable successful manual payment attempt and one confirmed order. The person making the sale is the authenticated assigned agent; timestamp and optional mobile-money reference are correct.
- Same idempotency key and same request returns the same order/tickets without duplicate commission, attempt or inventory change. Reusing the key with changed buyer/tier/quantity/method/reference fails. Concurrent duplicate requests also issue once.
- Concurrent agents buying the final inventory cannot oversell; failure rolls back every related row and inventory increment. Verify group-size ticket count and agent ticket limit semantics.
- Ticket issuance, commission creation, sold increment, order/payment record and audit are atomic; no tickets on failed sale. Email delivery failure does not invalidate already-issued tickets and is surfaced separately.
- Agent and attendee ticket views show the expected ticket rows/QRs. Guest email delivery and matching verified-account claim work; different/unverified emails cannot claim. Assignment revocation does not remove existing customer access.

### Attendee journey, reporting, refunds and launch operations

- Public attendee can browse, choose category/quantity, see only eligible agents, select/contact an agent and receive clear next-step instructions; no direct checkout alternative or payment form remains.
- Empty agent list, sold-out tier, stale inventory, assignment pause/revoke, and event cancellation each produce a safe explanatory state and do not create an order.
- Basic agent/organiser/admin sales counts, revenue, method, tier and commission totals reconcile to confirmed manual sales; unconfirmed/failed/refunded sales are excluded or separately labeled. Personal data is role-scoped.
- Exercise the approved agent-sale refund route end-to-end. Validate ticket invalidation, order/payment/refund records and commission treatment. If not safe, verify the in-app agent-sale refund path is frozen and the documented support escalation is usable.
- Confirm Admin/organiser/agent pages still load when migration 096 is absent; hidden withdrawal and cash-handover features do not block sale, assignment, reporting or validation pages.
- Verify the existing iHela route cannot initiate a new agent-less attendee sale, while historical records, stored provider data, approved support queries and source code remain intact.
- Rehearse one event from organiser approval and event publication through invitation, agent sale, attendee ticket access, QR scan and administrator support. Document monitoring, ownership and rollback before launch.

## 9. Implementation sequence

### Phase 0 — Freeze scope and establish evidence

1. Treat this document as the authoritative agent-only MVP scope. Do not apply migrations, change production data, or launch direct attendee checkout.
2. In disposable staging, capture migration history and catalog state; compare 093–097 with prior 088–092 and earlier object dependencies. Record missing/alternate migrations and all final functions, grants, RLS, triggers and constraints.
3. Inventory in-flight payment/order records and decide a safe cutover for existing direct attendee orders before closing server initiation. Preserve all history and iHela code/configuration.
4. Record baseline tests for currently working discovery, event/tier management, organiser approval, agent invitation, agent sale, ticket access, check-in and admin visibility. Do not rebuild modules that pass.

### Phase 1 — Establish the supported agent backend

1. Review and, only if missing and dependency-complete, stage the reviewed 093 assignment/access-control layer. Do not apply the 093 file blind; inspect its broader commission and test-checkout replacements and its DML/backfill effects.
2. Review and, only if missing and dependency-complete, stage 094's manual sale/payment attempt, buyer claim and required order/payment structure. Keep payment-attempt mutation server-controlled. Leave cash-handover reconciliation dormant.
3. Ensure final sale RPC repeats all authorization, assignment, pricing, availability, inventory, buyer and receipt checks and atomically records sale/payment/tickets/commission/idempotency/audit. Source review found `record_agent_manual_sale` in 094 already implements this transaction and the agent dashboard already calls it. The attendee-discovery RPC is drafted in the manual SQL file but is not deployed; staging must establish migration 093/094 readiness and verify the function's grants and result filtering.
4. Verify assignment revocation and membership deactivation are immediate for new sale/validation RPCs, retain historical records, and are auditable. Fix only demonstrated gaps.

### Phase 2 — Remove the attendee direct-sale path; preserve future provider code

1. **Source implementation complete; backend contract pending:** EventDetailPage now presents category/quantity selection, assigned-agent choices, and organizer contact/payment-next-step instructions. It does not create an order. The public discovery RPC draft must be deployed and tested before the list can load in a live environment.
2. **Partial:** the React `/checkout` route now displays the agent-only policy and never mounts the direct CheckoutPage; existing iHela/provider implementation remains in source. Free checkout is not offered from the event page. Server/RPC/Edge Function direct-order and provider-initiation paths remain open/unverified and must be closed before launch; payment-return and stale pending-order cutover also need separate review.
3. Disable organiser-side manual paid sale and issuance so it cannot bypass an event's authorized agents. Retain organiser sales reporting, event/tier tools, and attendee lists.
4. Keep account verification, My Tickets, agent-sale emails and verified account-claim behavior; test ownership and access boundaries.

### Phase 3 — Make existing agent modules launch-safe

1. Keep the existing agent dashboard/sale form and organizer invite/assignment UI where they pass staging. Correct only gaps in public contact, stale assignment visibility, permissions, payment receipt acknowledgement, sale outcome handling and customer ticket delivery.
2. Remove payout/wallet/withdrawal controls from the MVP surface and remove any dashboard hard dependency on commission-release/096 payout-attempt relations. Preserve historical withdrawal data and records.
3. Keep authorized agent validation and existing organizer/admin operations. Remove the ability for a selling-only assignment to validate.
4. Keep basic sale/commission reporting. Clearly distinguish commission earned from any manual payout; record manual payout evidence in the approved operational process without generating a false QPassa payout ledger record.

### Phase 4 — Stage, pilot and release

1. Pass every applicable negative authorization, assignment/revocation, idempotency, inventory concurrency, atomicity, ticket claim/access, validation and reporting test in section 8.
2. Complete refund policy and test decision for agent-issued tickets. Keep unsupported refund paths frozen rather than presenting them as functional.
3. Rehearse one approved organiser, one published event, a small invited agent group and real-world cash/mobile-money procedures. Confirm support, monitoring, email and incident ownership.
4. Launch a controlled pilot only after all blockers pass. Monitor failed/duplicate sales, oversell attempts, assignment revocations, ticket issuance, email delivery, check-in and refund escalations. Keep 096/097 unapplied.

## 10. Postponed scope

- Migration 096 and automated agent withdrawals/payout attempts.
- Automated commission recovery, clawbacks, advanced partial-refund commission allocation and negative-balance collection.
- Multi-provider payout integrations and advanced commission analytics.
- Complex agent cash-handover reconciliation and migration 097.
- Automated attendee iHela/card checkout as an alternate MVP sales model (preserve for possible future approval only).
- New sales/commission architecture, parallel order/payment ledgers, extensive redesigns of existing dashboards, and unrelated platform features.
- Advanced organisation verification workflows beyond the existing organiser application/approval required to operate.

## 11. Launch checklist

- [ ] Correct agent-only model is enforced in public UI **and** backend authorization.
- [ ] Public event page lists only available authorised agents and no direct attendee checkout. (UI route is implemented; discovery RPC is not deployed or staging-verified.)
- [ ] Direct/manual organiser paid issuance and new agent-less iHela/demo/card paths are inaccessible to clients and backend callers.
- [ ] Current migration history and final staging catalog are documented; dependencies 093–095 were reviewed before selecting any migration.
- [ ] Migrations were not applied to production by this plan; 096 and 097 remain unapplied.
- [ ] Agent invitation, verified activation, event/tier permissions, can-sell/can-validate separation and immediate revoke pass staging.
- [ ] Server validates payment receipt, price, buyer, method, amount and assignment; payment/order records are immutable to clients.
- [ ] Idempotency, atomic issue, inventory locking, group-size semantics and concurrent last-ticket tests pass.
- [ ] Agent sales, tickets, basic commissions and organizer/admin visibility reconcile; no payout is falsely recorded.
- [ ] Attendee receives/claims tickets through verified account access; QR validation and duplicate-scan protection pass.
- [ ] Agent-sale refund policy is tested or that processing route is frozen with a documented support procedure.
- [ ] iHela source and existing records are preserved but cannot create new direct attendee sales in the MVP.
- [ ] Agent, admin and organiser screens load with 096 absent; payout/cash-handover modules are not launch dependencies.
- [ ] Staging rollback, monitoring, support owner and event-day incident procedure are documented.

### MVP Implementation 01 completion record

- **Implemented in source:** event-scoped attendee agent selection and contact instructions; single-category selection compatible with `record_agent_manual_sale`; group-size inventory handling; free-tier unavailability messaging; fail-closed agent lookup; checkout deep-link gate; preserved auth, agent recording flow, My Tickets, ticket claim, and iHela source.
- **Not completed / release blockers:** the discovery SQL is a reviewable manual draft, not a deployed database contract; migration 093/094 deployment state remains unverified; no agent-specific public contact/payment-instructions fields exist; no live/staging scenario tests were possible; server-side agent-less checkout/provider APIs are not closed by this UI-only milestone. Selection/contact is not a recorded order status, and tickets are displayed only through the existing issued-ticket/My Tickets path.
- **Database actions:** none. No migrations or SQL scripts were executed, and no production or staging data was accessed or modified. Migration 096 was not implemented or applied.

- **Backend closure implementation:** migration `098_agent_only_mvp_backend_close.sql` closes legacy direct-order, test-payment, provider-confirmation, and organiser-issued paid-sale RPCs. The public agent discovery contract is included. Legacy iHela/provider code and records are preserved, while Edge payment initialization/status/demo/webhook routes now reject MVP direct sales. Migration 096/097 remain unapplied.
- **Source validation status:** static SQL authorization assertions were added for migration 098. A staging database was not available, so migration deployment, RLS, concurrency, inventory, idempotency, refund, QR, and direct-payment denial scenarios remain unexecuted.

### MVP Implementation 02 — frontend completion record

- **Implemented in source:** integrated attendee discovery/detail/auth/account/ticket pages; agent assigned-event, sale, sales-history, commission, ticket, and validation pages; organiser event/tier/inventory, agent assignment, attendee/report, refund-review and settings workflows; platform administration for users, organisers/applications, events, sales/orders/tickets, refunds, audit, and essential settings.
- **Agent-only policy:** public ticket selection proceeds to backend-discovered eligible agents and organiser-public contact instructions. Agent selection/contact is not represented as a confirmed purchase. `/checkout` does not mount direct attendee payment. Organiser direct paid-sale issuance remains disabled.
- **Postponed controls:** agent withdrawal/payout UI is excluded from navigation; organiser cash-handover reconciliation controls are hidden. Migration 096/097 remain postponed. Legacy payout records/code are preserved.
- **Administrator overview:** recent agent-sales display is connected to actual agent sale rows. Empty recent-sales/orders states do not present BIF zero as real platform activity.
- **Validation:** `npm.cmd run build` passed on 2026-11-22; `pnpm exec tsc --noEmit` reports project-wide diagnostics (duplicate translation keys, an ES2020 `replaceAll` lib mismatch, and existing page typing issues). The attendee discovery PromiseLike typing issue found during this pass was corrected. The build emits a main-chunk size warning above 500 kB. No runtime tests, browser/device inspection, database operation, or staging integration test was run.
- **Readiness:** frontend source is ready for staging validation. Staging/production readiness remains blocked on deployment verification and end-to-end authorization, agent sale, inventory/idempotency, ticket claim/email, QR, refund, and direct-payment denial tests listed in sections 3, 4, 6, and 8. No production deployment was performed.
