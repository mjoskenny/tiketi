# QPassa — Phase 8 Deployment Readiness and Financial Integrity Audit

**Audit date:** 2026-11-22  
**Scope:** Source migrations 088–095, financial lifecycle source paths, prepared staging tests, and application build.  
**Database validation status:** **Not performed.** No migration was applied and no database session or production/staging connection was used. No production data was changed.

## Verification legend

- **Verified from source:** Read directly in migration/application source.
- **Verified by local test:** Executed locally in this workspace.
- **Verified against database:** Requires an actual disposable/staging database session; none was available.
- **Not tested:** Requires staging or database execution.

## 1. Migration dependency and status report

### Migration status summary

| Migration | Source role | Dependencies | Source status | Database status |
|---|---|---|---|---|
| 088 | Organizer applications, verification, private documents, initial platform-administrator table | Existing profiles, organizers, organizer verification fields, storage; relies materially on migration 067's verification workflow | Additive compatibility migration; creates/rewrites governance metadata | Not verified against database |
| 089 | Permission catalog, role permissions, audit foundation | 088's platform-administrator helper/table | Additive | Not verified against database |
| 090 | Permission-key checks and privileged platform operations | 089 permission helpers; 088 compatibility helper | Replaces selected functions | Not verified against database |
| 091 | Single trusted platform-administrator model | 088/089/090 | Normalizes 088's `super`/`regular` values and profile compatibility | Not verified against database |
| 092 | Phase 3 organizer governance and RLS replacement | 091 admin model, existing organizer/member/role tables | Replaces organizer and financial RLS policies and helper behavior | Not verified against database |
| 093 | Agent memberships, assignments, validation, sales, commission lifecycle | 032, 043, and organizer membership/role schema | Additive; adds idempotency and snapshot fields | Not verified against database |
| 094 | Manual-agent cash/mobile-money sale and handover | 093, 029/082-style payment tables, ticket tiers/orders/commissions | Additive; revokes legacy sale RPC | Not verified against database |
| 095 | Refund-aware commission reversals and withdrawal balance updates | 060, 066, 090, 093, 094 | Replaces existing refund trigger, commission trigger, refund RPCs, and withdrawal checks | Not verified against database |

### 088–095 ordering

1. 088 creates `platform_administrators`, application/verification objects, and data compatibility updates.
2. 089 adds the permission catalog and audit tables.
3. 090 adds permission enforcement and replaces platform platform-operations/refund/withdrawal functions.
4. 091 normalizes the administrator model to one `admin` assignment type and replaces admin helper/RPC behavior.
5. 092 replaces organizer/member RLS and governance RPCs; it depends on the normalized admin model.
6. 093 extends agent assignments/invitations/sales/commission ledger and adds the trigger-based commission lifecycle.
7. 094 adds manual payment, agent sale, and cash-handover RPCs and direct-write revocations.
8. 095 adds refund-ledger fields, refund reversal behavior, net commission/withdrawal calculations, and replaces later copies of affected functions.

The final executable versions are consistent with ordering: 091 replaces 088/089 admin helpers, 092 replaces organizer policies, 095 replaces the 093 commission trigger and 094-era withdrawal/refund functions where required.

### Migration 088 data changes

Verified from source:

- Inserts profile-role `admin` accounts into `platform_administrators` as regular active assignments.
- Intentionally creates no super administrator in 088.
- Converts existing approved organizers with no application into `reapplication_required` and creates draft reapplication rows.
- Does not approve or grant a badge in the application INSERT itself.
- Migrates verification status/verified fields to compatible values inside a guarded workflow.
- Configures a private verification-document bucket and storage policies.
- Does not delete or rewrite orders, payments, commissions, refunds, withdrawals, transactions, agent sales, or ticket records.

Migration 088 is not standalone: migration 067's verification guard/workflow fields and migration 015/067-era organizer verification columns must already exist. Migration 088 additionally references `is_organizer_member`, which is first created in 017 and replaced in 092. This dependency is why 088–095 must be applied in order; it cannot safely be assumed by filename alone.

### Duplicate/replaced objects

No conflicting duplicate objects remain after sequential application, but the source intentionally replaces the same names in later migrations:

- `is_platform_admin`, `is_super_admin`, `has_platform_permission`, `set_platform_administrator`
- `review_ticket_refund`, `admin_review_ticket_refund`, `review_organizer_withdrawal`
- `record_agent_sale_after_payment`
- `record_processed_refund_transaction`
- `request_agent_withdrawal`, `request_organizer_withdrawal`

These are orderly replacements, not parallel implementations. A database deployment must verify migration history and the final function definitions rather than infer application by file presence.

### Source-level object/dependency findings

- 093 modifies existing agent tables and creates the uniqueness constraints/RAFS used by 094/095.
- 094 creates or augments `payment_attempts`; it reuses the existing order transaction and commission triggers.
- 095 adds foreign keys for refund request/transaction and a unique refund ledger index.
- 095's historical backfill aborts if `sale.quantity` conflicts with summed order items or if a historical commission is missing.
- 095's backfill counts historical processed ticket refunds in processing order.
- 088's storage bucket update is compatible, but private bucket/privacy and signed URLs need database verification.

### Security-definer and search-path review

Verified from source:

- The 093–095 operational and financial RPCs are `SECURITY DEFINER`.
- 093/094 use fixed `SET search_path = public, pg_temp` where shown.
- 095 refund/withdrawal/refund-review RPCs use fixed search paths; most use `public, pg_temp`, while agent/organizer withdrawal and review functions use `public`.
- Internal 095 commission reversal/helper, trigger, legacy trigger replacement, and 094 internal sale trigger/handover functions revoke direct execution where shown.
- Public/anon RPC execution is revoked for sensitive 093–095 functions.
- Migration 095 grants authenticated direct `SELECT` only for refund/commission/ledger rows and relies on RLS and RPC authorization for writes.

A database catalog test is still needed to confirm final function owners, EXECUTE grants, proconfig search paths, trigger enablement, and policy/privilege state after the complete migration chain.

## 2. Financial lifecycle and inconsistency map

```mermaid
flowchart TD
  A[Agent quote] --> B[Duplicate/retry lock]
  B --> C[Agent assignment and inventory checks]
  C --> D[Create pending order and order items]
  D --> E[Create succeeded manual payment attempt]
  E --> F[Confirm order]
  F --> G[Issue tickets and increment sold]
  G --> H[Order trigger creates commission]
  H --> I[Commission ledger positive entry]
  J[Ticket owner submits refund] --> K[Ticket-specific pending refund]
  K --> L[Organizer approves/rejects]
  L --> M[Platform support verifies external provider refund]
  M --> N[Processed refund status]
  N --> O[Refund transaction trigger]
  O --> P[Commission reversal trigger/helper]
  P --> Q[Ticket/order status and net balance]
  Q --> R[Agent withdrawal]
  Q --> S[Organizer withdrawal]
  T[Cash sale] --> U[Agent cash handover]
  U --> V[Cash reconciliation]
```

### Atomicity findings

- Manual sale order, payment attempt, order confirmation, ticket issuance, sold count, agent sale, commission, transaction, and audit notification happen in one PostgreSQL transaction source path.
- Same retry submission is protected by a transaction advisory lock and agent-sale `client_request_id` uniqueness.
- Tier inventory is row-locked and the tier sold count is checked and updated in the transaction.
- Refund status, refund transaction, and commission reversal execute in the processed-refund trigger and should commit or roll back together.
- Repeated refund processing is blocked by refund status rules and refund-request ledger uniqueness.
- Concurrent refunds lock the commission row plus per-agent/per-organizer advisory locks.
- Agent withdrawal locks per-agent and subtracts outstanding/ledger reversals.
- Organizer withdrawal locks per-organizer and reserves payout in the transaction ledger.

### Potential inconsistency points

1. External provider refund confirmation is not itself verified by migration 095. Marking a refund `processed` is the trusted boundary; the database does not call or inspect the payment gateway.
2. Ticket refund uses `order_items.unit_price` for the refund transaction, while commission allocation uses original commission/expanded sale quantity. These are separate calculations and can diverge for tiers, service fees, or grouped tickets.
3. Handover and refund have no shared explicit advisory lock for the agent/event scope. A handover calculates outstanding cash from confirmed, paid sales, while a concurrent refund changes sale status/refund records in another transaction.
4. Agent withdrawal has no confirmed agent-withdrawal ledger entry or processing RPC found in migration source. Request balances are reserved while `requested/processing`, but a paid/rejected lifecycle and ledger posting require database verification and may leave status/eligibility inconsistencies.
5. Organizer withdrawal reserves pending payout in `transactions`, but 095 net commission and transaction ledger calculations should be tested for repeated payout requests and simultaneous refunds.
6. Order-level cancellation/refund and ticket-level refund are two paths. 095 makes order-level reversal reverse only remaining commission, reducing over-reversal, but the trigger branch is only reached for order status transitions.
7. Historical agent sales/commissions whose order-item quantity differs from agent-sale quantity abort migration 095 backfill, rather than guessing.

## 3. Refund and commission verification

Verified from source:

- Partial reversal target is based on stored original commission and cumulative distinct processed tickets:
  `T = round(C × R / Q)`, capped at `C`.
- Only the difference `T - already reversed` is inserted.
- Original `commissions.amount` and `rate` are not changed.
- Historical assignment-rate changes are ignored; the sale snapshot and commission snapshot are used.
- Refund ledger uniqueness is per refund request, and ledger idempotency uniqueness is also retained.
- Full refund of all ticket count targets the full original commission; remaining commission reverses are only the difference.
- Order-level reversal checks prior reversal ledger rows and reverses only the remaining amount.
- Concurrent different-ticket refunds on the same sale lock the commission row and agent/organizer advisory keys.
- Refund and agent withdrawal share agent and organizer advisory serialization, although this requires staging/database confirmation.
- Processed refund trigger failure should roll back refund status and transaction/ledger inserts in the same PostgreSQL transaction.
- Already disbursed commissions are not represented by a clawback/negative-balance model. 095 records the reversal but has no outstanding recovery obligation table or function. Finance policy remains required.

### Equal per-ticket allocation assessment

The current source supports one ticket tier per manual sale and stores expanded quantity consistently in `agent_sales.quantity` and `order_items.quantity`. Migration 095 applies equal per-ticket allocation through count proportion only. This is correct for a sale whose all tickets have one value and commission is purely proportional to sale subtotal.

It is not necessarily correct for one order containing different ticket prices or tiers. The migration will reject only quantity mismatches; it does not calculate attribution from each tier's subtotal. The refund amount transaction uses `order_items.unit_price`, and the commission target uses only total commission × ticket count. Therefore:

- **For manual sales:** equal allocation likely approximates each ticket if one tier and fixed unit price, subject to group-size expansion.
- **For mixed-tier/online/historical orders:** equal allocation is not a proof of correct attributable commission.
- **Business decision required:** define whether commission reversals should be proportional to ticket face value, to original commission, or to original tier-specific service/commission rules; and whether equal count remains acceptable for simple tiers.

## 4. Security and authorization

### Verified from source

- Manual sale checks the signed-in active assigned agent, `can_sell`, active date range, approved organizer, published event, tier assignment, sales limits, inventory, and positive server-calculated amount.
- Manual sale cannot accept a caller-supplied amount or price.
- Duplicate/changed retry payload is rejected; inventory is serialized with an assignment/tier lock pattern.
- Refund submission is attendee-owned and requires the ticket's order customer, unused ticket, confirmed order, and no existing pending/approved/processed request.
- Organizer refund review checks organizer `orders` permission and explicitly rejects an agent who owns the attributed sale.
- Platform refund processing checks `orders.support` and also rejects the attributed agent reviewer.
- Direct authenticated writes are revoked for refund requests, commissions, commission ledger, payment attempts, and cash handovers.
- RLS on 093–095 financial tables exists, with agent/organizer/platform-read policies in source.
- Revoking an organizer-member status triggers assignment revocation in 093.
- Agent ticket validation rechecks the active assignment on every scan and checks for processed refund.
- Platform admin authority is database-backed by `platform_administrators` plus permission catalog/RPC checks after migration 091/092.

### Source-level permission concerns

- 088 initially defines `is_super_admin` as super-only, but 091 deliberately replaces it to equal `is_platform_admin`. This is final ordered behavior, not a remaining conflict.
- 088/091/092 have several compatibility replacements. Database checks are required to ensure no earlier policy/function survived unexpectedly.
- 093 `complete_test_ticket_order` remains callable by authenticated users. Source appears to restrict it to the caller's own non-agent order, but it is test/payment-oriented and should be removed or service-role-only before production if this migration is deployed.
- 094 keeps direct `SELECT` on payment attempts; RLS is the data boundary and must be verified against the actual database.
- Organizer commission-ledger read policy is currently owner-only, while 092 platform admin and 095 platform admin policy are included. Team members may need explicit permission; source does not give ledger access solely through generic organizer permissions.

### Public/attendee exposure

- Private verification documents use a private Storage bucket and owner/admin object RLS.
- Ticket validation RPC intentionally does not return email/phone.
- Buyer, organizer, and platform RLS needs staging verification; no public exposure was found in source for payment/commission/handover/refund tables.

## 5. Staging test plan

Existing prepared SQL:

- `supabase/manual/test_phase5_agent_manual_sales.sql`
- `supabase/manual/test_phase5_agent_manual_sales.md`
- `supabase/manual/test_phase7_refund_aware_commissions.sql`
- `supabase/manual/phase7_refund_aware_agent_commissions.md`

Run only after migrations 088–095 are applied to a disposable staging database.

### Executable catalog checks

1. Run `test_phase5_agent_manual_sales.sql` for function presence, grants, idempotency indexes, trigger presence, RLS, and direct-write blocks.
2. Run `test_phase7_refund_aware_commissions.sql` for 095 columns, refund trigger, direct-write privileges, refund ledger invariants, snapshots, and stale sale status.
3. Query migration history and final catalog definitions for all objects/functions/triggers/policies/grants named in this report.

### Two-session concurrency matrix

Use separate authenticated PostgreSQL/PostgREST sessions and disposable fixtures:

| Scenario | Sessions | Required assertions |
|---|---|---|
| Duplicate manual sale | A + B submit same request key/payload | Same order ID; one payment attempt, ticket set, commission, ledger, audit, and transaction |
| Inventory exhaustion | A + B use distinct request keys for final unit | Exactly one succeeds; sold count increments once |
| Duplicate refund processing | A processes same request twice, or A + B race | One refund transaction and one reversal ledger row |
| Concurrent partial refunds | A + B process different tickets | Cumulative reversal follows formula; no over-reversal; exactly one row per request |
| Refund vs withdrawal | Refund processing and agent/organizer withdrawal start together | Both serialize; withdrawal eligibility sees committed reversal state |
| Handover vs handover | Two managers issue distinct handovers beyond outstanding cash | Combined approved handovers never exceed collected cash |
| Handover vs refund | Handover and refund of a cash sale race | No stale collected/handed balance; final sale, refund, and handover reconciliation are consistent |
| Full refund after partial refunds | Process partial requests, then remaining ticket(s) | Remaining commission only; sale/refund status and total reversal = original C |
| iHela checkout/refund | Existing attendee card/mobile checkout plus ticket refund | Payment transaction, refund transaction, ticket invalidity, and commission behavior match policy |
| Agent validation after refund | Refunded ticket is scanned | Agent RPC returns ineligible; revoked assignment is rejected before validation |
| Organizer boundaries | Organizer A and B, team member, agent, and unrelated user | Cross-organization rows and direct writes are denied |
| Platform admin boundaries | Active/revoked platform admins and unrelated profiles | Permission keys, read policies, and privileged RPCs match database assignments |

## 6. Staging deployment checklist

- Create a disposable staging project/branch and snapshot its migration history.
- Confirm migrations 060, 066, 090, 093, 094, and 095 are not silently marked applied before their dependencies.
- Back up staging and capture row counts for financial/order/ticket tables.
- Apply migrations 088–095 in exact sequence, stopping on any error.
- Run catalog/grant/RLS and prepared SQL checks.
- Verify private bucket and Storage object policies.
- Create verified organizer, agent, platform-admin, team-member, and attendee fixtures.
- Test one-tier, grouped-ticket, mixed-tier, cash, mobile-money, card/iHela, and historical fixtures.
- Execute all two-session scenarios.
- Force a ledger insert/trigger failure and confirm transaction rollback.
- Force external refund failure before a `processed` transition and confirm no refund transaction/reversal is committed.
- Reconcile commission originals, reversal rows, withdrawal requests, refund transactions, and handovers.
- Require finance/product sign-off on mixed-tier allocation and already-disbursed clawback policy.
- Capture the migration and database catalog report before production approval.

## 7. Production migration plan

1. Freeze ticket sales/refunds/commission withdrawals and UI routes before migration if full operational freeze is possible.
2. Export Supabase project reference, migration history, and schema dump/backup.
3. Backup all financial and historical tables, particularly orders, tickets, payment attempts, refund requests, transactions, commissions, commission ledger, withdrawals, and handovers.
4. Create a rollback point and confirm restore capability in a staging environment.
5. Apply migrations 088–095 in transaction-safe migration order through normal migration deployment; never edit migration history or mark unapplied migrations applied.
6. Run read-only catalog/invariant checks first; do not proceed if migration 095 aborts on inconsistent historical quantities.
7. Reconcile historical processed refunds through 095 backfill.
8. Run staging SQL and concurrency matrix again against restored staging snapshots.
9. Reconcile provider refund receipts for already-processed tickets before changing UI processing state.
10. Release database migration, then UI, Edge Function, and operational controls in that order only after sign-off.
11. Monitor financial invariants, refund-trigger failures, commission over-reversal queries, direct privilege checks, and migration logs.

### Rollback

- Code/UI rollback first: disable manual sales, refund processing, and withdrawal entry routes before removing database functions/triggers.
- Preserve all financial history. Do not truncate, rewrite, or delete commissions/refunds/transactions/ledger rows.
- Do not restore direct client writes or re-enable legacy order-only commission behavior.
- Database rollback of 095 requires a separately reviewed migration that preserves appended ledger fields and historical reversal rows.
- 088–092 rollback must consider governance data and reapplication state; no migration in this audit should be reversed as a shortcut.

## 8. Refund and commission test results

- **Source verification:** Refund formula, idempotency, trigger, snapshot, and over-reversal source logic reviewed.
- **Local test execution:** No database SQL behavioral tests or concurrency tests were executed.
- **Build verification:** `npm.cmd run build` completed successfully.
- **Prepared SQL:** 095 and 094 companion SQL scripts are available but not run against a database.
- **Database verification:** Not performed.
- **Not tested:** Actual duplicate processing, concurrent refund, refund/withdrawal serialization, handover concurrency, iHela refund, revoked assignment validation, and RLS tenant boundaries.

## 9. Unresolved business decisions and technical blockers

### Business decisions

1. Confirm whether equal ticket-count commission allocation is acceptable for mixed-tier orders.
2. Choose tier-based, face-value, or original-commission reversal allocation for mixed tiers.
3. Define recovery for a reversal on an already-paid commission: no clawback/negative-balance policy exists.
4. Define whether reversals carry forward negative agent balances or require organizer/agent settlement outside QPassa.
5. Confirm grouped-ticket refund valuation for `order_items.unit_price` versus actual ticket group/tier price.
6. Confirm external provider refund success evidence and whether platform processing may occur before provider confirmation.
7. Confirm commission payout status and agent withdrawal lifecycle (`requested`, `processing`, `paid`, `rejected`).

### Technical blockers

1. No staging/production database session was supplied, so migration status and live grants/policies cannot be claimed.
2. No agent withdrawal processing/admin RPC or commission-ledger withdrawal posting was found in the inspected migrations. The paid-withdrawal lifecycle and ledger reduction need database/source verification.
3. No explicit clawback or outstanding recovery obligation is modeled.
4. Cash handover lacks an explicit shared lock with refund processing in source.
5. Historical 095 backfill can fail closed on inconsistent order-item/agent-sale quantities; staged reconciliation is required.
6. `complete_test_ticket_order` should be explicitly removed or restricted in production.
7. Live database migration history 088–095 must be queried; files do not prove application.
