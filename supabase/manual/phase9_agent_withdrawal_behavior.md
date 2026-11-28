# Phase 9 agent withdrawals — staging behavior and concurrency matrix

**Status:** Prepared, not executed. Use only a disposable staging database after reviewing and applying migrations through 096 through the normal migration process. Do not use production financial records.

## Preconditions and fixtures

Prepare:

- One staging agent with at least two available commissions and a known total net balance, each linked to an agent sale and organizer.
- One second unrelated agent, one organizer owner/team member, one platform administrator with `finance.withdrawals.view` and `finance.withdrawals.review`, and one authenticated non-admin.
- A confirmed agent sale with at least two valid tickets and a processed-refund fixture path for tests 9–11.
- A payout provider sandbox/manual transfer environment capable of returning distinct failed and successful references. Do not report a payout as confirmed before the external transfer actually succeeds.
- Record starting rows/counts for `agent_withdrawals`, `commission_ledger`, `agent_withdrawal_payout_attempts`, `agent_withdrawal_events`, `platform_audit_events`, commissions, and refund requests.

The supported Phase 9 operations are:

- Agent request: `request_agent_withdrawal(p_amount, p_payment_method, p_payment_reference, p_client_request_id)`.
- Agent cancellation: `cancel_agent_withdrawal(p_withdrawal_id)`; only while `requested`.
- Admin review: `review_agent_withdrawal(p_withdrawal_id, 'processing' | 'rejected', p_note)`.
- Begin/claim before sending funds: `begin_agent_withdrawal_payout(p_withdrawal_id, p_attempt_key)`. This creates the sole active attempt and audit event; do not initiate an external transfer before it succeeds.
- Failed provider attempt: `record_agent_withdrawal_payout_failure(p_withdrawal_id, p_attempt_key, p_failure_reason, p_provider_reference)`; it finalizes the started attempt as failed.
- Successful payout confirmation: `confirm_agent_withdrawal_payout(p_withdrawal_id, p_attempt_key, p_payout_reference)`; only after the external payout is confirmed. It finalizes the same started attempt.

## Behavioral cases

| # | Scenario | Procedure | Required assertion |
|---|---|---|---|
| 1 | Request within balance | With available net commission `B`, request whole amount `0 < A <= B`, unique client key | One `requested` row; one `requested` event; no commission withdrawal debit yet; active reservation equals `A`. |
| 2 | Request exceeds balance | Request `B + 1` | RPC rejects; no withdrawal or event inserted; commission/ledger unchanged. |
| 3 | Two simultaneous requests | Use two independent sessions and distinct request keys; combined amounts exceed `B` | At most one succeeds; active reservations never exceed net allocable commission. Losing transaction leaves no partial row/event. |
| 4 | Duplicate request submission | Submit identical payload and same client request UUID twice, including retry after simulated lost response | Both return the same withdrawal UUID; exactly one request and one request event. Reuse key with changed amount/method/destination is rejected. |
| 5 | Admin approval / processing | Admin invokes review to `processing` with eligible request | Status becomes `processing`; event and platform audit identify actor and previous/new states; reservation remains; no payout debit. Non-admin is rejected. |
| 6 | Successful payout | Begin an attempt, execute external payout once, then confirm that attempt with actual unique provider reference | One attempt transitions `started → confirmed`, one paid status, platform/event audit rows, negative commission-ledger allocations totaling exactly `-amount`, each linked to source commission/withdrawal/attempt. |
| 7 | Failed payout | Begin an attempt, receive a confirmed provider failure, then record failure using that attempt UUID and reason | Attempt transitions `started → failed`; parent remains `processing`; no withdrawal debit; full reservation remains. Retry requires a new attempt key and another begin call. |
| 8 | Rejected request / release | Admin rejects a requested/processing withdrawal with a reason, only when no attempt is `started` | Status becomes `rejected`; audit/event is appended; no payout debit; amount is removed from active reservations and may be requested again if still available. Rejection during an unresolved attempt is refused. |
| 9 | Refund before withdrawal | Process a ticket refund first, then request against balance reduced by migration 095 | Reversal is committed once; request is limited to current net available commission. No allocation uses the reversed amount. |
| 10 | Refund during processing | Race refund processing against payout-attempt claiming in separate sessions, then resolve the provider attempt | Shared per-agent lock serializes claim/refund. If refund commits first, the claim rechecks and can fail for insufficient net balance. If a payout attempt is already `started`, refund processing is rejected until the provider outcome is recorded. After confirmed payout, a retried refund appends its reversal and exposes a per-commission recovery residual; after confirmed failure, the refund may process without a payout debit. |
| 11 | Refund after payout | Confirm payout, then process a ticket refund against the paid commission | Original commission remains; reversal is appended; source-specific residual is visible for recovery review if disbursed amount exceeds remaining entitlement. Future commission remains independently available; no automatic deduction occurs. |
| 12 | Repeated payout confirmation | Call confirmation twice with the exact same attempt key and reference; then try a different key/reference | Exact retry returns the prior attempt and adds no ledger/event/payout row. Different confirmation is rejected; unique reference and one-success constraints hold. |
| 13 | Unauthorized and tenant boundaries | Agent requests another agent's information; unrelated user calls admin RPCs; organizer queries agent withdrawal/attempt/event tables; try direct writes | Admin mutations require `finance.withdrawals.review`; platform-wide reads require `finance.withdrawals.view`; an agent sees only own records; organizer sees no agent financial records; direct authenticated INSERT/UPDATE/DELETE fails. |

## Two-session concurrency procedure

Use two independent authenticated PostgreSQL/PostgREST sessions. Synchronize their starts from the test harness or a human barrier; sequential calls in one session do not test lock behavior. Set each session's authenticated identity to a disposable staging user and capture the returned IDs/errors.

### Concurrent same-key retry

Run in both sessions at the same time with the same agent, amount, payment destination, and `p_client_request_id`. Both responses must return one UUID. Then verify:

```sql
SELECT COUNT(*) AS matching_requests,
       COUNT(DISTINCT id) AS distinct_request_ids
FROM public.agent_withdrawals
WHERE agent_user_id = '<agent-uuid>'
  AND client_request_id = '<shared-request-uuid>';
```

Expected: `matching_requests = 1`, `distinct_request_ids = 1`.

### Competing distinct-key reservations

With net available balance `B`, run two simultaneous requests using different client UUIDs, amounts `A1` and `A2`, where `A1 <= B`, `A2 <= B`, and `A1 + A2 > B`. Exactly one must commit. Verify:

```sql
SELECT COALESCE(SUM(amount), 0) AS reserved
FROM public.agent_withdrawals
WHERE agent_user_id = '<agent-uuid>'
  AND status IN ('requested', 'processing');
```

Expected: reserved amount is no greater than the pre-test net balance; one request succeeds and the other fails atomically.

### Refund versus payout attempt claim

Prepare a processing withdrawal whose amount is fully covered before the race and an approved ticket refund that will reduce that same commission's net balance. In Session A call the trusted refund-processing RPC; in Session B call `begin_agent_withdrawal_payout`. Start both together. Verify either valid serial outcome:

- Refund commits first: the payout claim rechecks the reduced balance and rejects if reservations are no longer covered; no external transfer should be initiated from a rejected claim.
- Payout claim commits first: refund processing is rejected while the payout attempt is `started`. Resolve the provider result first. If payout is confirmed, retrying the refund appends the reversal and any recovery residual to that commission; if the provider confirms failure, record the failure, then retry refund processing.

After the claim, do not assume the provider transfer succeeded. The active claim prevents another attempt and prevents refund completion until the provider outcome is known; it does not itself represent a payout.

### Two concurrent confirmations for one payout

First call `begin_agent_withdrawal_payout` concurrently from two separate authorized admin sessions for one processing withdrawal using distinct attempt keys. Exactly one claim should succeed; the other is rejected by the per-withdrawal row lock / active-attempt uniqueness. Do not send funds from the losing session. Then call `confirm_agent_withdrawal_payout` concurrently from two sessions using the successful attempt key and same provider receipt reference. Both calls may return the same attempt UUID, with one confirmed attempt, one set of ledger allocations, and one paid event. A different key/reference after success must be rejected without a debit. The database claim must happen before the external transfer; it prevents two operators following the flow from simultaneously initiating transfers. A concurrent refund processor must fail while an attempt is started, then be retried after the payout result is finalized.

### Authorization and direct-write probes

From an authenticated agent and an unrelated organizer session, call each admin RPC and attempt direct `INSERT`, `UPDATE`, and `DELETE` on `agent_withdrawals`, `agent_withdrawal_payout_attempts`, and `agent_withdrawal_events`. Admin RPCs must fail without `finance.withdrawals.review`; admin reads must be limited to `finance.withdrawals.view`; organizers must see no agent records; direct client writes must fail. An agent must only see their own withdrawals, attempts, and events.

## Post-case reconciliation SQL

Run [test_phase9_agent_withdrawal_lifecycle.sql](test_phase9_agent_withdrawal_lifecycle.sql) after each scenario. Also compare the affected commission rows and ledger entries before/after. For each confirmed attempt:

```sql
SELECT a.id AS payout_attempt_id, a.withdrawal_id, a.amount,
       COALESCE(-SUM(cl.amount), 0) AS ledger_debit
FROM public.agent_withdrawal_payout_attempts a
LEFT JOIN public.commission_ledger cl
  ON cl.payout_attempt_id = a.id AND cl.entry_type = 'withdrawal'
WHERE a.outcome = 'confirmed'
  AND a.withdrawal_id = '<withdrawal-uuid>'
GROUP BY a.id, a.withdrawal_id, a.amount;
```

Expected: `ledger_debit = amount`; all allocation rows have the same withdrawal and agent, a non-null commission, and negative amount. Reconcile transfer references against the external provider sandbox receipt. Database records prove what the authorized operator recorded, not independent payment-provider settlement.

## Cleanup and evidence

Use only disposable fixtures. Do not delete financial ledger rows to reset the suite; restore/drop the disposable database or use new fixtures. Capture session IDs, RPC results, external test receipt references, before/after ledger totals, and catalog/invariant output. No test in this document has been executed for this audit.

## Phase 10.1 required two-session matrix

The following cases extend the earlier worksheet. "Not tested" means no database run has verified the result; source inspection alone is insufficient for concurrency approval.

| # | Session A action | Session B action | Required lock or constraint | Expected transaction result | Withdrawal status | Attempt status | Commission-ledger effect | Manual reconciliation? |
|---|---|---|---|---|---|---|---|---|
| 1 | Administrator A begins payout with key A | Administrator B begins payout with key B | Per-agent advisory lock plus withdrawal `FOR UPDATE` plus one active partial index | A claims; B blocks and rejects after A/row state is committed | `processing` | Exactly one `started` | No debit at claim | No, unless application crash leaves provider outcome unknown |
| 2 | Begin payout with attempt key K | Retry begin payout with the same key K | Per-agent advisory lock; `(withdrawal_id, attempt_key)` unique | Both resolve to the same started attempt/ID if key details match | `processing` | One `started` | No debit | No |
| 3 | Begin payout with key K1 | Begin payout with key K2 | One-active partial index | At most one starts; other rejects active/confirmed payout | `processing` | Exactly one `started` | No debit | No, unless external transfer occurs and outcome is not recorded |
| 4 | Begin payout/claim | Administrator rejects withdrawal | Per-agent advisory lock and withdrawal `FOR UPDATE` | If reject wins, claim fails status check; if claim wins, reject sees active attempt and fails | `processing` or unchanged | `started` only if claim won; otherwise no attempt | No debit | No for normal race; yes if provider transfer was already submitted |
| 5 | Begin payout/claim | Process ticket refund | Shared per-agent advisory lock; refund guard | If claim wins, refund processing is rejected while started; if refund wins, claim rechecks net balance and may reject | `processing` | `started` or none | No payout debit; refund reversal may commit only if guard/lock order permits | Yes if provider result is unknown |
| 6 | External transfer succeeds; application crashes before confirmation | No second request may claim | Unique active index; unresolved `started` state | Crash leaves attempt `started`, withdrawal `processing`, no debit; no automatic retry or external timeout | `processing` | `started` | No debit until confirmation RPC commits allocation | **Required**: independently reconcile provider settlement before success/failure/rejection |
| 7 | Record confirmed provider failure for key K | Use new key K2 to begin retry | Attempt terminal transition guard | Failure becomes immutable `failed`; no debit; retry creates new `started` attempt | `processing` | Old `failed`, new `started` | No debit for failed attempt | No if failure is independently confirmed; yes if result ambiguous |
| 8 | Confirm same key/reference twice | Concurrent or subsequent duplicate confirmation | Terminal guard, confirmed unique index, confirmation RPC replay logic | Both exact replays return the same attempt; no duplicate ledger/debit/event | `paid` | One `confirmed` | Exactly one negative debit set totaling payout amount | No unless reference evidence is disputed |
| 9 | Confirm reference R for withdrawal A | Confirm same R for withdrawal B | Global partial unique index in Migration 096 | Second value rejects if index and transaction observe first confirmation | Both `paid` as separate outcomes; duplicate must fail | Only B's attempt must not confirm | No debit for rejected duplicate | Yes if provider reports R for both or provider semantics are cross-provider |
| 10 | Confirm payout | Process approved refund | Shared per-agent advisory lock; reversal trigger | Confirmation commits paid/debits atomically; refund then adds reversal and may make commission residual negative | `paid` | `confirmed` | Reversal ledger entry; no automatic recovery deduction | Finance review if per-commission residual is negative |
| 11 | Process refund | Confirm unresolved payout | Shared per-agent advisory lock | If refund wins and removes coverage, confirmation/claim fails if active reservation is under-backed; if started already, refund guard blocks refund | `processing` or unchanged | `started` or none | No payout debit until confirmation; refund reversal only if transaction wins | Yes while provider outcome is unresolved |
| 12 | Administrator begins active attempt | Administrator role/review permission is revoked | Database permission check at later RPC calls | Existing external-transfer attempt remains unresolved; revocation does not auto-cancel or confirm it | `processing` | `started` | No debit until an authorized reconciliation occurs | **Required**: authorized operator reconciles; disable external submission |
| 13 | Agent cancels withdrawal | Administrator moves it to processing/rejects | Per-agent advisory lock and withdrawal `FOR UPDATE` | Either cancellation wins (withdrawal `cancelled`) or processing/rejection wins; loser rejects stale status | `cancelled`, `processing`, or `rejected` | No active attempt in normal cancellation race | No payout debit | No unless cancellation races an external/started payout |
| 14 | Administrator begins attempt for nonexistent UUID | — | Foreign key and explicit withdrawal lookup | RPC rejects; no attempt row/event | No withdrawal | No attempt | No ledger effect | No; possible request/input defect |

## Cleanup and evidence

Use only disposable fixtures. Do not delete financial ledger rows to reset the suite; restore/drop the disposable database or use new fixtures. Capture session IDs, RPC results, external test receipt references, before/after ledger totals, and catalog/invariant output. No test in this document has been executed for this audit.
