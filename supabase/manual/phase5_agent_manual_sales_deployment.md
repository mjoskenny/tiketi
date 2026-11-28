# Phase 5 manual agent sales — deployment and rollback review

## Scope

Migration `094_phase5_manual_agent_sales.sql` depends on the Phase 4 schema and functions in `093_phase4_agent_management_validation.sql`, including scoped `can_sell` assignments, `agent_sales.client_request_id`, `commission_rate_snapshot`, `agent_access_audit`, the payment-confirmation commission trigger, and trusted organizer authorization. Migrations 088–093 are not yet confirmed as deployed remotely. **Do not apply 094 remotely until the migration history has been verified and 088–093 have been reviewed/applied in order through the normal migration process.** No production migration or financial data was executed for this change.

## Existing records reused

- `orders` and `order_items` remain the order and item source of truth.
- `tickets` and `ticket_tiers` remain issuance and inventory sources.
- `agent_sales` stores the authenticated agent, assignment, paid state, ticket count, idempotency key, and commission-rate snapshot.
- `payment_attempts` stores the manual payment as provider `manual`, method `cash` or `mobile_money`, amount, BIF currency, succeeded status, authenticated collecting agent, collection time, optional Mobile Money reference, and limited audit metadata. It is not a new order or payment ledger.
- The existing order-confirmation transaction trigger creates the organizer transaction. The Phase 4 order status trigger updates agent sale status and records commission/commission-ledger entries once; its reversal behavior applies when an order changes to `refunded` or `cancelled` (see the Phase 6 refund blocker below).
- `agent_cash_handovers` is an operational receipt/reconciliation record, not another sale/payment ledger. It records organizer-confirmed cash handovers separately so a completed agent sale is never treated as proof the organizer received that cash.
- The migration revokes only the old `create_agent_sale_idempotent` entry point to prevent new gateway-pending agent sales. It does not remove existing pending sales or change attendee online payment APIs.

## Phase 6 transaction-integrity audit

- Removed the duplicate end-of-file compatibility bootstrap. The migration now creates/extends `payment_attempts` once, before RPC use, preserves the pre-existing customer/organizer read policies, and retains the updated-at trigger for databases that skipped migration 029.
- PostgreSQL executes each RPC call in one transaction. Order/order-item/sale/payment-attempt writes, confirmation triggers, ticket inserts, ticket-tier sold increments, organizer transactions, commission/ledger writes, and audit insert either commit together or roll back together. The RPC does not catch-and-ignore internal errors.
- Sale retries are serialized by authenticated agent plus request UUID. A retry now returns the prior order only when the stored assignment, tier, requested quantity, buyer details, method, and reference match; key reuse for a different payload is rejected.
- Ticket-tier `FOR UPDATE` serialization protects the sold counter and price read from concurrent tier changes. Different request IDs competing for the final inventory cannot both pass the locked sold-count check. The actual race tests still require two staging sessions.
- Ticket quantity, order item quantity, ticket rows, and sold counter use the expanded ticket count (`quantity × group_size`). Ticket QR values rely on the existing unique random UUID default and atomic validation; QR values are bearer secrets, not signed tokens.
- Cash handover checks serialize by agent/event balance and also by organizer/request UUID. Direct authenticated payment and handover writes are revoked; handover reads are exposed through the organizer-scoped RPC.
- **Refund blocker:** ordinary processed refunds are ticket-scoped. `admin_review_ticket_refund` updates `refund_requests`; migration 066 writes a refund transaction, but this path does not set the order to `refunded`/`cancelled` or update the agent sale. Consequently the 093 order-status trigger's commission reversal does not run for normal processed ticket refunds, including a request for every ticket. Finance/product owners must decide the full-order behavior before enabling production manual sales; no partial-refund commission policy is inferred here.
- The updated SQL file checks catalog, grants, RLS, triggers, idempotency indexes, and QR/commission uniqueness. The scenario matrix covers successful sales, retries, forced rollback, access denial, refunds, and two-session concurrency. Neither suite has been executed against any database.

## Apply procedure (staging first)

1. Confirm the remote migration history and schema include all dependencies from 088 through 093. Do not repair or mark migrations applied without an approved migration plan.
2. Back up the staging database and verify the target Supabase project/ref before applying.
3. Apply migrations 088–093 in normal sequence if they are genuinely unapplied; verify each migration result.
4. Review and apply 094 to staging using the repository's normal migration workflow.
5. Run `test_phase5_agent_manual_sales.sql` and the scenario matrix in `test_phase5_agent_manual_sales.md` with disposable, verified staging accounts, organizer, published event, ticket tier, and agent assignments. Run the concurrency case from two independent authenticated sessions.
6. Confirm manual sale results in orders, order items, succeeded payment attempt, agent sale, exactly matching ticket rows and tier sold count, one commission and ledger entry, one organizer transaction, and an audit row. Test both payment methods and retry the same request UUID.
7. Verify online customer checkout/iHela/DPO workflows independently; this change does not add gateway dependencies to agent sales or modify provider adapters.
8. After staging sign-off, deploy 094 through the approved production migration process. Do not edit historical financial rows to make dashboards match.

## Rollback

Rollback is a code-first operational rollback, not a financial-data deletion:

1. Disable the Phase 5 agent sale UI / route and redeploy the prior application build.
2. Revoke authenticated execution on `quote_agent_manual_sale`, `record_agent_manual_sale`, `claim_my_agent_manual_tickets`, `get_agent_cash_reconciliation`, and `record_agent_cash_handover` if the new path must be stopped immediately. Retain `payment_attempts` read policies and all recorded sales, tickets, commissions, ledger entries, transactions, audit rows, and handovers.
	If business owners explicitly choose to resume the previous gateway-dependent agent flow, review provider readiness and then separately re-grant the old RPC only as part of that approved rollback. Do not silently restore it as part of a Phase 5 rollback.
3. Do **not** delete or reverse successful manual sales, tickets, payment attempts, commissions, transactions, or cash handovers as part of application rollback. Refunds/cancellations must use the existing reviewed workflows.
4. Do not drop the added columns, index, policy, or method constraint in production as a routine rollback: they are additive and may contain records from the new workflow. If a schema rollback is specifically approved, first export and reconcile those records, then prepare a separate reviewed migration preserving the manual payment data and restoring the previous `payment_attempts.method` check only after all manual-method rows are migrated safely.

## Deliberate limits

- Supported methods in this rollout are cash and Mobile Money only. No card checkout, gateway session, or payment simulation is created for agent sales.
- Other manual methods are not exposed because there is no platform/organizer method configuration in this change.
- Reported cash collection is distinct from organizer cash receipt. The reconciliation view includes gross confirmed cash payments, recorded handovers, and their difference. Any negative difference or refund-related discrepancy requires human review; no automatic transfer or partial-refund policy is inferred.
- Guest buyers without an existing QPassa profile with a verified auth email initially retain the existing agent/order-holder delivery pattern. After the buyer signs into a QPassa account with the same verified email, the My Tickets page can claim matching completed manual-sale orders. An unverified profile matching the typed email is not assigned order ownership. Ticket email delivery remains a separate post-commit operation; email-delivery failure does not roll back an already committed sale or issued ticket.
- Ticket QR values use the tickets table's unique, random UUID default and are treated as bearer secrets looked up by the event-scoped validation workflow. They are not cryptographically signed tokens; uniqueness, unpredictability, and atomic one-time check-in must be verified in staging.
