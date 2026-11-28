# QPassa Phase 7 — refund-aware agent commissions

## Scope and dependencies

Prepared migration: `095_refund_aware_agent_commissions.sql`. It is additive and follows migration 094; it relies on refund request and transaction behavior from 060/066/090, the commission lifecycle from 093, and agent-assisted sales from 094. No production migration was executed. Apply only after confirming the deployed migration history and reviewing all dependencies.

## Existing refund and commission flow

1. A buyer uses `request_ticket_refund(ticket_id, reason)`. The RPC locks an unused ticket, checks order ownership and confirmed order status, then inserts a ticket-specific `refund_requests` row as `pending`.
2. An authorized organizer may only review a pending request as `approved` or `rejected` through `review_ticket_refund`. This is not a payment-provider operation.
3. An authorized platform support user uses `admin_review_ticket_refund` to transition `approved` to `processed`, after the provider refund step. The RPC updates `refund_requests` in one PostgreSQL transaction and records its audit/notification. It does not update `orders.status`, `agent_sales.status`, or `tickets.status`; ticket validation instead checks for a processed refund request.
4. Migration 066's `record_processed_refund_transaction` trigger runs after a status change to `processed`. It records the existing organizer `transactions` refund row with reference `refund-<request UUID>`.
5. Migration 093's `record_agent_sale_after_payment` trigger creates a commission on order confirmation and reverses the full commission only on an order status transition to `refunded` or `cancelled`. Ordinary ticket refund processing leaves the order confirmed, so this trigger's reversal branch does not run.

The gap is therefore a mismatch between the actual ticket-scoped refund transition and the legacy order-status-only commission reversal trigger.

## Phase 7 implementation

- Reuses the existing `refund_requests`, `transactions`, `agent_sales`, `commissions`, and `commission_ledger` records. No parallel refund or financial ledger is introduced.
- Extends the existing successful-refund trigger to append a commission-ledger reversal only on a newly processed refund. The transaction row and any commission adjustment are one transaction; exceptions roll back both.
- Keeps a sale in `paid` state during partial refunds; marks it `refunded` only after all distinct tickets in that agent sale have been processed for refund. The order's existing status is not rewritten by a ticket-scoped refund.
- Adds request/transaction references, original sale/commission/rate snapshots, refunded and cumulative ticket counts, processing actor, and processing timestamp to reversal ledger rows. Original commission rows and their `amount`/`rate` stay unchanged.
- Serializes per-agent and per-organizer refund adjustments with the same advisory locks used by their payout RPCs; the commission row lock also serializes distinct ticket refunds for the same sale.
- Adds a unique refund-request ledger key and preserves the existing idempotency key on the ledger. An already processed request cannot be processed again through the RPC, and a duplicate ledger insert is a no-op.
- Updates the legacy order-status reversal to reverse only the remaining commission after ticket-level reversals. Thus mixed order-level and ticket-level reversal paths cannot reverse more than the original amount.
- Revokes direct client writes to refund requests and commission records. Existing security-definer refund RPCs remain the write path. Both organizer and platform refund review RPCs explicitly reject an agent reviewing their own attributed sale. Commission ledger reads are scoped to the agent, owning organizer, or platform administrator.
- Updates agent and organizer withdrawal checks to subtract ledgered reversals while preserving the original commission amount. Agent, organizer, and platform-admin commission reporting now uses ledger reversals for net amounts while retaining original commission amounts.

## Partial-refund calculation

For an agent sale with original commission amount $C$, original ticket quantity $Q$, and cumulative distinct processed ticket refunds $R$, the cumulative target reversal is:

$$T = \min\left(C, \operatorname{round}\left(C \cdot \frac{\min(R,Q)}{Q}\right)\right)$$

The new ledger reversal is the non-negative difference between $T$ and the amount already reversed for that commission. The final refunded ticket therefore receives any rounding remainder, and the total ledger reversal is capped at $C$. The calculation uses the stored original commission amount/rate and sale quantity; it never consults a newly configured assignment rate.

The current agent sale flow supports one ticket tier per order and stores the expanded ticket quantity consistently in `agent_sales.quantity` and `order_items.quantity`. Phase 7 validates that agreement before allocating a reversal. Historical rows that do not match fail closed and need manual review instead of guessing an allocation.

## Test status and staging matrix

The companion SQL file `test_phase7_refund_aware_commissions.sql` contains catalog/grant checks and database-wide invariants. It has not been run because no database session/fixtures were supplied. The following behavioral scenarios still require a disposable staging database and authenticated actors:

| Scenario | Expected result |
| --- | --- |
| No refund | No refund reversal ledger row; original commission/rate/amount remain unchanged. |
| Pending or approved, not processed | No refund transaction or commission reversal is created until the authorized backend processing transition succeeds. |
| One-ticket partial refund | One processed request, one refund transaction, and one idempotent commission reversal row; cumulative target follows the formula. |
| Multiple-ticket partial refund | Each processed ticket is linked to its own ledger row; cumulative allocation is rounded from the original commission and never exceeds it. |
| Full-order ticket refund | Processing every ticket reverses exactly the remaining commission; commission status becomes reversed without deleting its original row. |
| Repeated processing | A second call for an already finalized request is rejected; no duplicate transaction or ledger reversal appears. |
| Concurrent ticket refunds | Two independent DB sessions processing different tickets of the same sale serialize; aggregate reversal equals the cumulative target and never exceeds the commission. |
| Failed refund | A processing-trigger failure rolls back the status update, refund transaction, and commission ledger changes together. |
| Rejected request | No refund transaction or commission reversal is created. |
| Agent self-review | An agent who owns the attributed sale cannot approve, reject, or process its refund, even if separately granted organizer order access. |
| Commission reversal failure | Force a ledger constraint/insert failure in staging; refund status and transaction must roll back. |
| Existing non-agent order | Refund transaction remains on the existing path; no agent commission row is required or created. |
| Existing online-payment refund | An agent-attributed online sale uses the same stored commission and ticket allocation; gateway/provider refund handling remains external and unchanged. |
| Historical preservation | Original commission row, rate, amount, order subtotal, tickets, request and transaction references remain; reversal entries retain actor/time/quantity. |
| Mixed order-level reversal | A prior ticket refund followed by an approved order cancellation/refund records only the unreversed remainder. |
| Concurrent payout | Refund and agent/organizer withdrawal lock paths serialize; neither payout can use a stale pre-reversal balance. |

After each behavioral case, assert for every commission that `-SUM(negative reversal ledger amounts) <= commissions.amount`, the original commission row is unchanged, and each processed agent refund has exactly one refund-linked reversal ledger row (including zero-amount rows where integer rounding allocates zero).

## Deployment and rollback considerations

1. Verify migration history through 094 in the target project; review 060, 066, 090, 093, and 094 dependencies in order. Back up staging and verify the project/ref before applying.
2. Apply 095 only to a disposable staging database first. Run the companion SQL checks and the behavioral matrix above, including independent-session concurrency and forced-failure tests. Do not mark unapplied migrations as applied to bypass dependencies.
3. Reconcile historical processed agent refunds; the migration backfills their ledger allocations in processing order. If a sale's commission or order-item quantity is missing/inconsistent, the migration aborts transactionally and requires data review.
4. Verify provider-side success is completed before support marks a request `processed`. This migration treats the existing authorized processed transition as the successful-refund boundary; it does not call payment gateways or prove an external provider transfer.
5. Rollback is code-first: disable ticket-refund processing and the relevant UI/RPC route before disabling the database trigger. Retain all refund transactions, original commissions, and reversal ledger rows. Do not delete/rewrite financial history or restore direct client writes. Re-enabling the old order-only trigger without the refund hook would reintroduce the accounting gap. Any schema rollback needs a separate reviewed migration and must preserve the appended ledger audit fields.

## Remaining financial/product blocker

Reversing a commission already paid to an agent records the full accounting history but cannot retrieve funds that have already been disbursed. The existing schema has no agent receivable/clawback or negative-balance carry-forward policy. Finance must confirm how to settle such reversals before production rollout; the migration does not invent a recovery policy. The existing refund transaction amount calculation for grouped ticket tiers also uses `order_items.unit_price`; this pre-existing refund valuation behavior is not changed by Phase 7 and should be separately confirmed before production use.
