-- STAGING ONLY. Run with psql or SQL editor after migrations 088-090.
-- This is an assertion checklist, not a data-preservation migration.
-- Replace test UUID placeholders only with disposable staging auth users.

BEGIN;

DO $$
BEGIN
  IF current_database() = 'postgres' THEN
    RAISE NOTICE 'Verify this is a dedicated staging database before running assertions.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'has_platform_permission'
  ) THEN RAISE EXCEPTION 'Missing has_platform_permission()'; END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'set_platform_administrator'
  ) THEN RAISE EXCEPTION 'Missing set_platform_administrator()'; END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'record_platform_audit_event'
  ) THEN RAISE EXCEPTION 'Missing record_platform_audit_event()'; END IF;
END $$;

-- Required permission catalog checks.
DO $$
DECLARE
  missing_count INTEGER;
  missing_keys TEXT;
BEGIN
  SELECT COUNT(*) INTO missing_count
  FROM (VALUES
    ('platform.dashboard.view'), ('platform.settings.view'), ('platform.settings.manage'),
    ('platform.audit_logs.view'), ('users.view'), ('users.search'), ('users.support'),
    ('users.suspend'), ('admins.view'), ('admins.create'), ('admins.update'),
    ('admins.deactivate'), ('admins.permissions.manage'), ('organizers.view'),
    ('organizers.support'), ('organizers.applications.view'), ('organizers.applications.review'),
    ('organizers.verification.review'), ('organizers.badges.manage'), ('events.view_all'),
    ('events.moderate'), ('events.suspend'), ('orders.view'), ('orders.support'),
    ('tickets.view'), ('tickets.search'), ('tickets.validate'), ('agents.view'),
    ('agents.invite'), ('agents.assign'), ('agents.update'), ('agents.suspend'),
    ('finance.dashboard.view'), ('finance.transactions.view'), ('finance.withdrawals.view'),
    ('finance.withdrawals.review'), ('finance.payouts.manage'), ('finance.commissions.manage')
  ) required(permission_key)
  WHERE NOT EXISTS (
    SELECT 1 FROM public.platform_permissions p
    WHERE p.permission_key = required.permission_key
  );

  IF missing_count > 0 THEN
    SELECT string_agg(required.permission_key, ', ' ORDER BY required.permission_key)
    INTO missing_keys
    FROM (VALUES
      ('platform.dashboard.view'), ('platform.settings.view'), ('platform.settings.manage'),
      ('platform.audit_logs.view'), ('users.view'), ('users.search'), ('users.support'),
      ('users.suspend'), ('admins.view'), ('admins.create'), ('admins.update'),
      ('admins.deactivate'), ('admins.permissions.manage'), ('organizers.view'),
      ('organizers.support'), ('organizers.applications.view'), ('organizers.applications.review'),
      ('organizers.verification.review'), ('organizers.badges.manage'), ('events.view_all'),
      ('events.moderate'), ('events.suspend'), ('orders.view'), ('orders.support'),
      ('tickets.view'), ('tickets.search'), ('tickets.validate'), ('agents.view'),
      ('agents.invite'), ('agents.assign'), ('agents.update'), ('agents.suspend'),
      ('finance.dashboard.view'), ('finance.transactions.view'), ('finance.withdrawals.view'),
      ('finance.withdrawals.review'), ('finance.payouts.manage'), ('finance.commissions.manage')
    ) required(permission_key)
    WHERE NOT EXISTS (
      SELECT 1 FROM public.platform_permissions p
      WHERE p.permission_key = required.permission_key
    );

    RAISE EXCEPTION 'Permission catalog missing keys: %', missing_keys;
  END IF;
END $$;

-- Invariant: no anonymous or PUBLIC execution grants for privilege-management or audit-recording RPCs.
DO $$
DECLARE
  unsafe_grants INTEGER;
  unsafe_details TEXT;
BEGIN
  SELECT COUNT(*) INTO unsafe_grants
  FROM information_schema.routine_privileges rp
  WHERE rp.specific_schema = 'public'
    AND rp.routine_name IN (
      'set_platform_administrator',
      'record_platform_audit_event',
      'require_platform_permission'
    )
    AND rp.grantee IN ('PUBLIC', 'anon');

  IF unsafe_grants > 0 THEN
    SELECT string_agg(rp.routine_name || ' granted to ' || rp.grantee, ', ' ORDER BY rp.routine_name, rp.grantee)
    INTO unsafe_details
    FROM information_schema.routine_privileges rp
    WHERE rp.specific_schema = 'public'
      AND rp.routine_name IN (
        'set_platform_administrator',
        'record_platform_audit_event',
        'require_platform_permission'
      )
      AND rp.grantee IN ('PUBLIC', 'anon');

    RAISE EXCEPTION 'Unsafe PUBLIC/anon RPC grants found: %', unsafe_details;
  END IF;
END $$;

-- Last-platform-administrator invariant.
DO $$
DECLARE
  admin_count INTEGER;
BEGIN
  SELECT COUNT(*) INTO admin_count
  FROM public.platform_administrators
  WHERE administrator_type = 'admin'
    AND active = TRUE
    AND revoked_at IS NULL;

  IF admin_count < 1 THEN
    RAISE EXCEPTION 'Staging bootstrap required: no active platform administrator exists. First verify the target Auth UUID and run supabase/manual/bootstrap_platform_admin.sql only in staging.';
  END IF;
END $$;

ROLLBACK;
