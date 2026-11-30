# Phase 5 agent manual sales — staging test matrix

**Status:** Prepared, not executed. Run only on a dedicated staging database after verifying and applying migrations 088–094 there. Never run these scenarios against production financial records.

## Disposable fixture

Create a verified staging organizer, one published future event, at least two ticket tiers (one ordinary and one with remaining quantity exactly one), and separate confirmed agent accounts. Create active event assignments with `can_sell=true`, plus fixtures for an unassigned user, a revoked assignment, and an active assignment with `can_sell=false`. Ensure the platform ticket-sales switch is enabled and record initial counts for each relevant tier, order, ticket, payment attempt, transaction, agent sale, commission, commission-ledger entry, and audit row. Use buyer emails with a verified matching account, an unverified matching profile, and no matching profile.

## Behavioral cases

| Case | Action | Expected result |
| --- | --- | --- |
| Cash sale | Quote a valid tier, submit with `cash`, `p_payment_received=true`, and a fresh request UUID | One confirmed order, succeeded manual payment attempt in BIF, paid attributed agent sale, expected order items, exactly one ticket per ticket unit, sold count incremented, one payment transaction, one commission and ledger entry, one manual-sale audit row |
| Mobile Money sale | Repeat with `mobile_money` and an optional transaction reference | Same completed lifecycle; payment attempt and order retain the reference; no gateway session or polling is created |
| Invalid amount | Change ticket price after quote, submit the sale, and compare the stored payment attempt with the newly recalculated server total; also verify the RPC has no amount/price parameter | Server commits only the trusted current total or rejects stale inventory/status; frontend-supplied totals cannot affect amount |
| Unassigned agent | Call quote and sale RPC for an assignment belonging to another user | RPC rejects; no orders, attempts, tickets, commissions, or audit sale rows created |
| Revoked assignment | Revoke assignment, then call sale RPC using that assignment id | RPC rejects with no financial or ticket rows created |
| Agent without sales permission | Set assignment `can_sell=false`, then call quote and sale RPC | Both reject; no records created |
| Sold-out category | Submit against a tier with `sold = quantity` | RPC rejects; no confirmed order or payment attempt created |
| Event sales closed | Set event to draft/cancelled or platform `ticket_sales_enabled=false`, then submit | RPC rejects; no confirmed order/payment/ticket/commission records created |
| Duplicate sale submission | Submit the same full request and `p_client_request_id` twice, including retry after simulated response loss | Both responses identify the same order; only one payment attempt, agent sale, commission, ledger entry, audit sale, and ticket set |
| Reused retry key with changed payload | Submit a successful request, then reuse its UUID while changing assignment, tier, quantity, buyer details, method, or reference | The second call is rejected as a retry-key conflict and creates no additional rows |
| Forced payment-record failure | Use a fresh request UUID but a Mobile Money reference already used by another `manual` payment attempt | The unique-reference violation aborts the RPC; order, item, agent sale, tickets, tier sold count, payment, commission, transaction, and audit changes from that attempt all remain unchanged |
| Concurrent duplicate submission | From two independent authenticated sessions, submit identical payloads with the same request UUID at the same time | Both responses identify the same order; only one payment attempt, agent sale, commission, ledger entry, audit sale, and ticket set exists |
| Concurrent final ticket | From two independent agent sessions, start separate RPC calls for the same final available ticket using different request UUIDs | Exactly one sale succeeds; tier sold increments once; one order/payment/ticket/commission set is committed; losing transaction leaves no partial rows |
| Ticket consistency | For each successful manual order, compare order item quantities to tickets by `order_id`, tier, and event; inspect QR uniqueness | Ticket count equals item ticket quantity; every ticket has matching order/tier/event and valid status; QR values are unique; known buyer profile owns the order, otherwise agent owns the order and buyer details remain on order/tickets |
| Guest buyer claim | Complete a manual sale for an email without a QPassa profile, then create/sign into an account with that email and confirm the email address | Loading My Tickets calls the claim RPC; only confirmed manual orders matching the verified auth email transfer from the agent's temporary ownership to the buyer; tickets then load under that account; a different or unverified email claims nothing |
| Commission idempotency | Repeat a sale retry and invoke existing commission maturity processing | One commission per agent sale and one idempotent commission ledger entry |
| Order cancellation/full-order status transition | In staging, transition a completed agent order to `cancelled` and separately to `refunded` through the approved trusted workflow; repeat any supported transition path | The 093 order-status trigger changes the agent sale state and writes at most one commission reversal ledger entry. A retry or repeated status assignment must not create another reversal |
| Existing ticket refund workflow | Process a ticket-level refund through `admin_review_ticket_refund` for an agent sale, including a request covering every ticket in an order | The existing workflow records a refund transaction per processed ticket but does not update the order or agent-sale status. Therefore the 093 order-level commission reversal trigger does not run. Record this as a deployment blocker until finance/product owners decide whether full-ticket-order refunds should reverse the order commission; do not infer a partial-refund commission rule |
| Direct unauthorized RPC calls | Call all new RPCs unauthenticated; call handover/report as unrelated organizer; attempt direct authenticated `UPDATE` of payment attempts and direct insert/update of handover rows | RPC calls fail authorization; direct writes fail; no cross-organizer data is returned or modified |
| Handover over-report | Record partial cash handover, retry same request UUID, then try amount above remaining discrepancy | Same request UUID returns the existing handover; over-report is rejected; reconciliation shows collected, handed-over, and remaining discrepancy separately |
| Concurrent cash handovers | From two organizer-manager sessions, submit distinct handover request UUIDs whose combined amounts exceed the agent/event outstanding cash | At most the outstanding balance is recorded; one call is rejected after the per-agent/event lock rechecks the balance |

For concurrency scenarios, use two independent database sessions and synchronize the RPC starts (for example, launch both `psql` sessions from one shell barrier). Do not serialize the calls in one session: that would not exercise row-lock contention. Capture each returned order ID/error, then run the consistency assertions below after both calls finish. Run only with disposable staging fixtures.

## Consistency assertions after each successful sale

Use the order UUID returned by `record_agent_manual_sale` and verify:

- `orders.status = 'confirmed'`, `orders.payment_provider = 'manual'`, and `orders.total` equals the succeeded payment attempt amount.
- Exactly one matching `agent_sales` row belongs to `auth.uid()` and the expected assignment; it has `status = 'paid'` and `paid_at` set.
- The attempt has `provider = 'manual'`, supported method, `currency = 'BIF'`, `status = 'succeeded'`, `manual_collected_by = auth.uid()`, and collection timestamp set.
- Ticket rows match order item counts and the ticket tier's sold delta. No second issuance occurs on retry.
- Commission, ledger, organizer transaction, and `agent_access_audit` records each match the sale once.

The companion SQL file `test_phase5_agent_manual_sales.sql` checks RPC presence, forbidden public/anonymous execution, required columns, and write privilege revocations; it does not replace the authenticated scenario tests above.
