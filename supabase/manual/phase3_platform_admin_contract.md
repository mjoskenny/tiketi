# QPassa Phase 3 Platform Admin backend contract

This document describes the client contract for the Platform Admin dashboard. Creating migration files does not mean they are deployed. No production migration is executed by this implementation.

## Migration dependencies

- `088_application_access_verification.sql` provides the application, application-review, verification-document and verification-history tables, the private `organizer-verification-documents` bucket, and the original application review RPC.
- `089_platform_permissions_audit.sql` provides the permission catalog and `platform_audit_events`.
- `090_backend_permission_enforcement.sql` provides `require_platform_permission` and backend enforcement for existing platform operations.
- `091_single_platform_admin_model.sql` normalizes trusted administrator assignments and makes `is_platform_admin()` the one-admin-model database check. Migration 088's compatibility `is_super_admin()` resolves to this same admin function only after 091.
- `092_phase3_platform_admin_governance.sql` is new and must be applied before application or verification decisions in this UI can succeed. It enforces the application/verification permission keys, records audit events, preserves review histories, supports changes requested, document review, and explicit badge grant/revocation. It also replaces legacy owner policies/helpers so organizer data access requires `account_status = 'approved'` at the database layer.

The repository does not establish whether these migrations are present in any hosted database. Confirm the target database migration history and run the project's normal reviewed deployment process before enabling Phase 3 review operations. Do not treat successful local compilation as confirmation that a remote RPC exists.

## RPC contracts used by the UI

- `is_platform_admin()` returns a boolean. The client fails closed if this call errors or does not return `true`.
- `review_organizer_application(p_application_id uuid, p_decision text, p_reason text, p_internal_notes text)` accepts `approved`, `rejected`, or `changes_requested`; rejection and changes require a reason. It returns the updated application row, creates/updates an approved organizer only on approval, appends `organizer_application_reviews`, and writes the platform audit event.
- `review_organizer_verification(p_organizer_id uuid, p_decision text, p_note text)` accepts `approved`, `rejected`, or `changes_requested`; non-approval decisions require a note. It writes the verification history and platform audit event.
- `review_organizer_document(p_document_id uuid, p_status text, p_note text)` accepts `accepted`, `rejected`, or `changes_requested`; rejection and changes require a note. It records document review metadata and an audit event.
- `manage_organizer_verified_badge(p_organizer_id uuid, p_verified boolean, p_reason text)` explicitly grants/revokes an existing badge; all changes require a reason and are auditable. This is never run automatically for existing organisations.
- `request_organizer_verification(p_organizer_id uuid)` remains owner-only and records a submitted history row.

The RPC layer is authoritative. UI role checks only prevent accidental rendering; they do not authorize any privileged database mutation.

## Private verification documents

The client reads document metadata through `organizer_documents` RLS, then calls Supabase Storage `createSignedUrl` for the private bucket with a 60-second lifetime. The UI never constructs a public URL. Bucket privacy and storage-object RLS from migration 088 must be verified in the target database; signed URLs are bearer links and should not be copied into long-lived records.

## Known blockers

- Until migration 092 is deployed, the new application decisions, verification changes-requested flow, badge controls and document-review controls will surface the Supabase RPC error and will not show a success state.
- Until migrations 088 and 091 are deployed, the application and private document tables/bucket and the single-admin helper contract may not exist.
- Until migrations 089 and 090 are deployed, dashboard audit activity and permission-checked privileged operations may be unavailable.
- Until migration 092 is deployed, the client-side application-page guard is not a substitute for the database-side approved-organiser RLS restrictions described above. Apply and verify that migration before relying on the pending-applicant access boundary.
- This UI does not create missing application/verification tables, alter production data, or grant badges during dashboard loading.