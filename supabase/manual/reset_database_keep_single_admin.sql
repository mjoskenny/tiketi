-- DESTRUCTIVE, MANUAL OPERATOR SQL. Run in the Supabase SQL Editor only after
-- verifying project nunysxvsgoxyxywjtbku and taking a database backup.
-- Removes all app users and app data, then restores exactly one admin profile
-- and platform_administrators assignment for mjoskenny@gmail.com.
-- The matching Auth account must already exist and have a confirmed email.

BEGIN;

-- Fail before deleting anything if the email is absent, duplicated, or unverified.
DO $$
DECLARE
  target_id UUID;
  matches INTEGER;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'platform_administrators_administrator_type_check'
      AND pg_get_constraintdef(oid) LIKE '%administrator_type = ''admin''%'
  ) THEN
    RAISE EXCEPTION 'Apply migration 091_single_platform_admin_model.sql before this reset';
  END IF;

  SELECT count(*), min(id::text)::uuid
    INTO matches, target_id
  FROM auth.users
  WHERE lower(email) = lower('mjoskenny@gmail.com');

  IF matches <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one Auth user for mjoskenny@gmail.com; found %', matches;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = target_id AND email_confirmed_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'mjoskenny@gmail.com must have a confirmed Auth account';
  END IF;
END $$;

-- Preflight snapshot. Review the results before running this script.
SELECT 'auth.users' AS table_name, count(*) AS rows_before FROM auth.users
UNION ALL SELECT 'profiles', count(*) FROM public.profiles
UNION ALL SELECT 'organizers', count(*) FROM public.organizers
UNION ALL SELECT 'events', count(*) FROM public.events
UNION ALL SELECT 'orders', count(*) FROM public.orders
UNION ALL SELECT 'customers', count(*) FROM public.customers
UNION ALL SELECT 'tickets', count(*) FROM public.tickets
UNION ALL SELECT 'transactions', count(*) FROM public.transactions
UNION ALL SELECT 'agent_assignments', count(*) FROM public.agent_assignments
UNION ALL SELECT 'agent_invitations', count(*) FROM public.agent_invitations
UNION ALL SELECT 'platform_administrators', count(*) FROM public.platform_administrators;

-- Delete rows that restrict deletion of agent, event, organizer, and user rows.
DELETE FROM public.commission_ledger;
DELETE FROM public.commissions;
DELETE FROM public.agent_sales;
DELETE FROM public.agent_withdrawals;
DELETE FROM public.agent_cash_handovers;
DELETE FROM public.agent_access_audit;
DELETE FROM public.organizer_withdrawals;
DELETE FROM public.organizer_verification_reviews;
DELETE FROM public.organizer_application_reviews;
DELETE FROM public.organizer_documents;
DELETE FROM public.organizer_applications;
DELETE FROM public.refund_requests;
DELETE FROM public.ticket_validation_attempts;
DELETE FROM public.platform_audit_events;
DELETE FROM public.platform_administrators;
-- invited_by is a restrictive profile FK, so invitations must go before users.
DELETE FROM public.agent_invitations;
DELETE FROM public.organizer_withdrawals;
DELETE FROM public.agent_cash_handovers;

-- Remove all non-target accounts, cascading their owned profile data.
DELETE FROM auth.users
WHERE lower(email) <> lower('mjoskenny@gmail.com');

-- Clear purchase and business data owned by the retained target account too.
DELETE FROM public.agent_assignments;
DELETE FROM public.subscriptions;
DELETE FROM public.organizer_followers;
DELETE FROM public.event_favorites;
DELETE FROM public.notifications;
DELETE FROM public.transactions;
DELETE FROM public.orders;
DELETE FROM public.customers;
DELETE FROM public.events;
DELETE FROM public.organizers;
DELETE FROM public.organizer_members;
DELETE FROM public.organizer_roles;

-- Remove any non-cascading profile records; auth.users is now only the target.
DELETE FROM public.profiles
WHERE id NOT IN (SELECT id FROM auth.users);

-- Set the sole remaining account to admin and assign the trusted admin record.
UPDATE public.profiles p
SET email = u.email, role = 'admin'
FROM auth.users u
WHERE p.id = u.id AND lower(u.email) = lower('mjoskenny@gmail.com');

INSERT INTO public.profiles (id, email, full_name, role)
SELECT id, email, COALESCE(raw_user_meta_data->>'full_name', 'Platform Admin'), 'admin'
FROM auth.users
WHERE lower(email) = lower('mjoskenny@gmail.com')
ON CONFLICT (id) DO UPDATE SET email = EXCLUDED.email, role = 'admin';

INSERT INTO public.platform_administrators
  (user_id, administrator_type, active, granted_by, granted_at, revoked_at, notes)
SELECT id, 'admin', TRUE, NULL, NOW(), NULL, 'Single administrator after database reset'
FROM auth.users
WHERE lower(email) = lower('mjoskenny@gmail.com')
ON CONFLICT (user_id) DO UPDATE
SET administrator_type = 'admin', active = TRUE, granted_by = NULL,
    granted_at = NOW(), revoked_at = NULL,
    notes = 'Single administrator after database reset', updated_at = NOW();

-- Final invariants: exactly one auth account, and it is the requested admin.
DO $$
BEGIN
  IF (SELECT count(*) FROM auth.users) <> 1
     OR NOT EXISTS (SELECT 1 FROM auth.users WHERE lower(email) = lower('mjoskenny@gmail.com')) THEN
    RAISE EXCEPTION 'Reset invariant failed: auth.users is not exactly the requested account';
  END IF;
  IF (SELECT count(*) FROM public.profiles) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM public.profiles p JOIN auth.users u ON u.id = p.id
       WHERE lower(u.email) = lower('mjoskenny@gmail.com') AND p.role = 'admin'
     ) THEN
    RAISE EXCEPTION 'Reset invariant failed: profiles is not exactly one admin';
  END IF;
  IF (SELECT count(*) FROM public.platform_administrators
      WHERE administrator_type = 'admin' AND active AND revoked_at IS NULL) <> 1
     OR NOT EXISTS (
       SELECT 1 FROM public.platform_administrators pa JOIN auth.users u ON u.id = pa.user_id
       WHERE lower(u.email) = lower('mjoskenny@gmail.com')
         AND pa.administrator_type = 'admin' AND pa.active AND pa.revoked_at IS NULL
     ) THEN
    RAISE EXCEPTION 'Reset invariant failed: target is not the sole active platform admin';
  END IF;
END $$;

COMMIT;
