# QPassa Phase 9 — Agent Withdrawal Lifecycle and Financial Ledger Audit

**Audit date:** 2026-11-22  
**Scope:** Source migrations 032, 043, 088–095; commission and transaction records; agent, organizer, and platform-admin dashboard workflows; proposed migration 096 and staging tests.  
**Database status:** **Not performed.** No database session was available. No migration was applied and no production data was changed.  
**Frontend build:** Run separately after source changes; see the completion note in this report.

## Verification legend

- **Verified from source:** Inspected repository SQL or application code.
- **Prepared, not executed:** SQL migration or test artifacts created in this workspace.
- **Verified against database:** Requires a disposable/staging database; not performed in this audit.

## Executive finding

The existing agent withdrawal flow is incomplete and is not safe to treat as a completed payout lifecycle. An agent can create a `requested` row through an RPC, and the request RPC reserves the requested amount while status is `requested` or `processing`. However, migrations 043 and 095 define no agent-admin processing, rejection, cancellation, or payout-confirmation RPC. No source path changes an agent withdrawal to `processing` or `paid`, writes `entry_type='withdrawal'` to `commission_ledger`, links an agent payout to a transaction, or creates an agent payout audit event. The admin dashboard processes **organizer** withdrawals only, and its “mark paid” action is a status edit plus transaction update, not external payout verification.

Consequently, a `paid` agent withdrawal does not debit its commission balance. If a row is marked paid outside the inspected functions, the same commission can be requested again. No recovery obligation is modeled when a refund reversal follows a commission payout.

The proposed [096_agent_withdrawal_lifecycle.sql](supabase/migrations/096_agent_withdrawal_lifecycle.sql) introduces controlled transitions and attributable payout ledger entries, but now intentionally fails closed if any historical `paid` withdrawal exists or if a historical `processing` withdrawal has an unknown external outcome. The legacy schema has no successful-attempt or actual transfer-reference record, so those records must be reconciled through a separately reviewed process before any database application.

## 1. Existing implementation traced

### Tables and financial records

- Migration 032 defines `commissions` with immutable-in-practice original `amount`/`rate` columns and statuses `pending`, `available`, `paid`, and `reversed`. It also defines `commission_ledger` with entry types `commission`, `reversal`, and `withdrawal`, plus a `withdrawal_id` foreign key.
- Migration 032 defines `agent_withdrawals` with `requested`, `processing`, `paid`, and `rejected` statuses, destination details, `requested_at`, and `processed_at`. It has no client retry key, processor identity, payout receipt, failure attempt record, or cancellation status.
- Migration 093 writes positive commission ledger rows when an agent sale is confirmed and negative reversal rows when an order is refunded/cancelled. The commission row is not deleted or rewritten during reversal.
- Migration 095 adds ticket-refund reversal details to `commission_ledger` and replaces the agent withdrawal request calculation. It does not add any agent payout processor or payout ledger writer.
- Existing `transactions` payout records are associated with `organizer_withdrawals`; there is no agent-withdrawal link in that table. `payment_reference` on an agent withdrawal is the destination entered for payment, not a confirmed transfer reference.

Sources: [032_agent_security_and_sales.sql](supabase/migrations/032_agent_security_and_sales.sql#L160-L187), [093_phase4_agent_management_validation.sql](supabase/migrations/093_phase4_agent_management_validation.sql#L850-L900), [095_refund_aware_agent_commissions.sql](supabase/migrations/095_refund_aware_agent_commissions.sql#L303-L352), [066_organizer_withdrawals.sql](supabase/migrations/066_organizer_withdrawals.sql#L1-L40).

### Current agent withdrawal transitions

1. `request_agent_withdrawal(amount, method, destination)` in migration 043 requires an authenticated user and positive amount, then takes a per-agent advisory transaction lock.
2. It releases matured commissions, sums available commissions, subtracts withdrawals in `requested` or `processing`, and inserts a `requested` withdrawal. Migration 095 retains this reservation approach but subtracts refund reversal amounts from each available commission.
3. There is no source-defined agent transition from `requested` to `processing`, and no source-defined rejection, cancellation, or payout processing path.
4. There is no agent RPC that changes a request to `paid`, and no trigger that performs that transition.
5. The frontend calls the request RPC and displays withdrawal statuses. It does not pass a retry key, offer cancellation, or show payout receipts or attempts.
6. The platform admin payout view loads and reviews `organizer_withdrawals`; it does not load `agent_withdrawals`. Its organizer `review_organizer_withdrawal` RPC changes the status and transaction record after an administrator chooses “paid”, but this is not an agent payout flow and does not verify payment-provider settlement.

Sources: [043_commission_lifecycle.sql](supabase/migrations/043_commission_lifecycle.sql#L1-L89), [095_refund_aware_agent_commissions.sql](supabase/migrations/095_refund_aware_agent_commissions.sql#L303-L352), [AgentDashboardPage.tsx](src/pages/AgentDashboardPage.tsx#L365-L389), [AgentDashboardPage.tsx](src/pages/AgentDashboardPage.tsx#L521-L545), [AdminDashboardPage.tsx](src/pages/AdminDashboardPage.tsx#L1325-L1347), [090_backend_permission_enforcement.sql](supabase/migrations/090_backend_permission_enforcement.sql#L254-L296).

### Existing access and audit controls

- Migration 032 has an agent-own-row `SELECT` policy and a direct `INSERT` policy for own `requested` withdrawals. The inspected migrations do not revoke direct `INSERT`/`UPDATE`/`DELETE` on `agent_withdrawals`.
- Migration 095 explicitly revokes direct client writes to commissions, commission ledger, and refund requests, but not agent withdrawals.
- The 089 permission catalog already defines `finance.withdrawals.view` and `finance.withdrawals.review`; migration 090 uses the latter for organizer payout review, not agent payout review.
- The 089 `platform_audit_events` mechanism is available for authorized admin actions, but no agent withdrawal path writes an audit event.
- The organizer withdrawal policy is separate and does not grant organizers access to unrelated agents. There is no agent-withdrawal admin read policy in the inspected source; the existing admin UI does not query that table.

Sources: [032_agent_security_and_sales.sql](supabase/migrations/032_agent_security_and_sales.sql#L198-L226), [095_refund_aware_agent_commissions.sql](supabase/migrations/095_refund_aware_agent_commissions.sql#L26-L45), [089_platform_permissions_audit.sql](supabase/migrations/089_platform_permissions_audit.sql#L1-L116), [090_backend_permission_enforcement.sql](supabase/migrations/090_backend_permission_enforcement.sql#L254-L296).

## 2. Defect assessment

| Requirement | Existing source behavior | Finding |
|---|---|---|
| Requested withdrawals reserve balance | Request checks `requested` + `processing` against available commission | **Yes, source-verified.** |
| Processing remains reserved | Status is included in the outstanding sum | **Yes, if a row is processing.** No source RPC enters or exits this state. |
| Paid payout creates immutable debit | No agent payout RPC/trigger/ledger write found | **No.** The commission remains available and can be requested again. |
| Rejection releases reserve | Rejected is omitted from reserved statuses | **Accounting effect would release it, but no agent rejection path exists.** |
| Duplicate payout prevention | No successful-payout record or payout idempotency key | **No.** |
| Duplicate request prevention | No `client_request_id` on agent withdrawals; frontend request RPC sends no key | **No.** The per-agent lock prevents overspending by concurrent requests, not duplicate logical submissions. |
| Refund reversal before request | Migration 095 reduces net available commission; refund and request use the same per-agent advisory-lock convention | **Source-verified; staging concurrency remains untested.** |
| Refund reversal during processing | No payout processing path exists. Reservations remain status-based; a later payout must re-check the now-reversed balance | **No existing payout-time check.** The proposed confirmation checks that all active reservations remain covered. |
| Refund reversal after payout | 095 appends a reversal row, but no agent payout ledger allocation or recovery balance exists | **No recovery obligation or explicit settlement path.** No automatic future-earnings deduction is defined. |
| Platform admin reconciliation | Admin UI reads/reviews organizer payouts only | **No agent withdrawal reconciliation path.** |
| Traceable payout reference/audit | Destination reference exists on the request only; no transfer reference or agent audit event | **No.** |
| Organizer isolation | Existing agent withdrawal read policy is agent-own-row only | **No organizer access is granted by that policy; actual live RLS/grants remain unverified.** |
| Direct client writes protected | 032 permits own-row INSERT; inspected later migration does not revoke agent withdrawal writes | **No.** Direct protected-table writes are not fully closed in source. |

### Refund and commission interaction in migration 095

For each ticket-refund reversal, 095 derives a cumulative target from original commission amount and distinct processed ticket count, then writes only the difference from prior reversal entries. It serializes same-sale reversal work with the commission row and takes per-agent/per-organizer advisory locks. The request RPC also takes the per-agent lock and calculates each available commission net of negative reversal entries.

That protects request-time eligibility against a concurrent reversal in source. It does not provide an actual payout debit, an attributed payout per commission, or a receivable after a commission already left the platform. Migration 095 expressly preserves the original commission amount and writes reversal rows only. Its existing balance calculation is not proof of payout settlement.

Source: [095_refund_aware_agent_commissions.sql](supabase/migrations/095_refund_aware_agent_commissions.sql#L74-L160), [095_refund_aware_agent_commissions.sql](supabase/migrations/095_refund_aware_agent_commissions.sql#L303-L352).

## 3. Proposed lifecycle and financial invariants

```mermaid
stateDiagram-v2
  [*] --> requested: agent RPC / reserve net available
  requested --> processing: authorized platform admin / recheck all reservations
  requested --> cancelled: agent cancels before processing / release reserve
  requested --> rejected: authorized platform admin / reason required / release reserve
  processing --> processing: failed payout attempt / immutable attempt + audit / keep reserve
  processing --> paid: actual transfer confirmed / reference required / immutable debit allocation
  processing --> rejected: authorized platform admin / reason required / release reserve
  paid --> paid: duplicate confirmation with same key and receipt / no-op
  note right of paid: Later refund reversal is recorded against the original commission.
  note right of paid: Recovery is reported separately; no future earnings are auto-deducted.
```

### Prepared behavior in migration 096

- **Request:** requires a stable client UUID key, locks by agent, replays the same request only if the payload matches, releases matured commissions, and checks current net available commission minus all active reservations.
- **Reservation:** requested and processing withdrawals continue reserving the full amount. Failed provider attempts do not release the reservation. A post-request reversal that makes total reservations under-backed prevents processing/payout; an administrator can reject to release the request's reservation.
- **Processing:** only a platform caller with `finance.withdrawals.review` can enter processing. The function checks current coverage of all active requests under the same agent lock used by 095 refund reversals.
- **Successful payout:** `confirm_agent_withdrawal_payout` is separate from review/approval. It requires an attempt previously claimed by `begin_agent_withdrawal_payout`, a payout reference and retry key, and a processing request. It rechecks current net commission and reservations, transitions the claimed attempt to confirmed, allocates a negative `withdrawal` ledger entry to source commission rows, and sets the withdrawal to paid in the same transaction. Any failure rolls all those writes back.
- **Failed payout:** an authorized administrator records a confirmed provider failure against a previously started attempt. The attempt transitions once to failed; the request remains processing and reserved. A retry uses a new attempt key and new pre-transfer claim.
- **Active attempt:** only one started payout attempt is allowed per withdrawal. A started attempt blocks rejection and processed agent refunds until the external provider outcome is resolved; this avoids releasing funds or applying a reversal while a transfer may still settle.
- **Rejection:** only an authorized platform administrator can reject a requested/processing request; a reason is required and the reservation is released. The transition and actor are recorded in both the withdrawal event stream and platform audit log.
- **Cancellation:** an agent may cancel only while requested. Processing cannot be self-cancelled; a platform administrator rejects it after resolving the payout attempt.
- **Refund before payout:** negative reversal rows reduce that commission’s allocable balance; payout confirmation rechecks eligibility under a shared per-agent advisory lock.
- **Refund after payout:** the reversal remains attached to its original commission; allocated payout debits identify what was disbursed. A per-commission residual below zero is a visible recovery amount. It is not subtracted from another or future commission. No automatic deduction or collection action is introduced.
- **Legacy history:** migration 096 aborts if a historical paid agent withdrawal lacks commission-attributed ledger debit rows totaling exactly the paid amount. The source does not establish a safe allocation or provider receipt for such records; reconcile them manually before migration rather than inventing allocations.

### Financial invariants

1. Original `commissions.amount` and `commissions.rate` are never edited by the withdrawal lifecycle.
2. For each commission, available-to-withdraw is `max(0, original amount + reversal entries + payout-withdrawal entries)`. These entries are separately attributable to the same commission.
3. Total requested + processing withdrawal reservations cannot exceed current net allocable commission at request, processing, or payout confirmation.
4. After a successful payout, the aggregate commission-ledger debit for that payout attempt equals exactly the withdrawal amount and is negative.
5. A paid withdrawal has exactly one successful payout attempt, one unique transfer reference, and one corresponding aggregate set of immutable commission-ledger allocations.
6. A failed transfer creates an immutable failed-attempt record, not a payout debit. The request remains processing/reserved until retry or rejection.
7. A replay with the same request/attempt key and identical payload is a no-op; key reuse with changed payload is rejected.
8. Refund reversals are never erased or rewritten. A reversal after payout can produce an outstanding per-commission recovery balance; it does not silently offset a different commission.
9. Rejected/cancelled withdrawals have no payout debit and no active reservation.
10. Every status change, failure attempt, and payout confirmation has an append-only withdrawal event. Admin transitions also write `platform_audit_events`.
11. Only `finance.withdrawals.review` can process/reject/record payout attempts; only `finance.withdrawals.view` can read platform-wide agent payout records. Agents read their own rows. Organizers receive no agent-withdrawal policy.
12. The database is the authority for balance and transition checks; frontend balance display is informational only.

## 4. Prepared artifacts

- Proposed migration: [096_agent_withdrawal_lifecycle.sql](supabase/migrations/096_agent_withdrawal_lifecycle.sql)
- Catalog, privilege, and ledger-invariant checks: [test_phase9_agent_withdrawal_lifecycle.sql](supabase/manual/test_phase9_agent_withdrawal_lifecycle.sql)
- Two-session execution and behavioral matrix: [phase9_agent_withdrawal_behavior.md](supabase/manual/phase9_agent_withdrawal_behavior.md)
- Agent withdrawal UI changes: [AgentDashboardPage.tsx](src/pages/AgentDashboardPage.tsx) now sends stable retry keys, shows reservations net of ledger debits, and permits cancellation only for `requested` withdrawals. [AdminDashboardPage.tsx](src/pages/AdminDashboardPage.tsx) now has agent-specific processing, rejection, failed-attempt, and payout-confirmation actions. The “Confirm payout” action asks for the actual external reference and is distinct from approval.

The migration is a **proposal**, not applied. The SQL test artifacts are **prepared, not executed**. No staging, production, migration-history, function-grant, RLS, or concurrent-session database verification is claimed.

## 5. Unresolved decisions / rollout blockers

1. **Legacy paid/processing withdrawals:** identify any existing rows and reconcile each amount, commission attribution, and provider outcome/receipt. Migration 096 stops on any historical `paid` row and any unresolved `processing` row; it does not fabricate a successful payout attempt or receipt.
2. **External payout proof:** choose the operational evidence standard for a successful transfer. A reference captured by the RPC is traceable, but the database cannot independently verify a bank/mobile-money settlement.
3. **Recovery policy:** finance must decide if a reversal after payout becomes an agent receivable, is settled externally, is waived, or follows another approved process. This proposal reports a residual only; it does not create collection or deduction behavior.
4. **Under-backed in-flight requests:** decide expected support handling when a refund reversal occurs after request but before payout. The prepared design blocks processing/confirmation and retains the reservation until explicit rejection; no automatic cancellation is performed.
5. **Status and retry operations:** confirm that only requested withdrawals may be agent-cancelled and that failed attempts leave a request in processing until retry/rejection.
6. **Payout receipt retention:** decide whether transfer evidence beyond the unique external reference is needed (for example provider name, receipt URL, or retained document). No evidence upload is invented here.
7. **Commission maturity and eligible statuses:** current source only includes `available` commissions in the agent request balance. Confirm no uninspected production workflow relies on `commissions.status='paid'` or changes agent withdrawal statuses directly.

## 6. Test and validation status

- **Source verification:** migration 032/043/088–095 and current agent, organizer, and admin withdrawal workflows were inspected.
- **Prepared SQL:** migration 096 and the Phase 9 catalog/invariant and behavioral test materials were authored, but not run.
- **Database validation:** not performed. No database or production data was accessed or changed.
- **Frontend build:** `npm.cmd run build` succeeded (Vite production build, exit code 0). Vite emitted its existing large-chunk warning; no build error occurred. This build result does not validate migration SQL, database grants/RLS, payout settlement, or concurrency behavior.
