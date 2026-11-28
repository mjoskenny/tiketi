-- MANUAL, OPERATOR-ONLY SQL — run in Supabase SQL editor or psql as database owner.
-- DO NOT run in production, and DO NOT expose through an RPC or Edge Function.
-- Replace the placeholder with the verified Auth UUID of the chosen initial super admin.

BEGIN;

DO $$
DECLARE
  target_user_id UUID := '00000000-0000-0000-0000-000000000000'; -- REQUIRED: replace with verified auth.users.id
  auth_user_exists BOOLEAN;
  email_confirmed BOOLEAN;
  existing_super_admin_count INTEGER;
BEGIN
  IF target_user_id = '00000000-0000-0000-0000-000000000000' THEN
    RAISE EXCEPTION 'Set target_user_id to the verified Supabase Auth UUID before running bootstrap';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM auth.users WHERE id = target_user_id
  ), EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = target_user_id AND email_confirmed_at IS NOT NULL
  )
  INTO auth_user_exists, email_confirmed;

  IF NOT auth_user_exists THEN
    RAISE EXCEPTION 'Target Auth UUID does not exist';
  END IF;
  IF NOT email_confirmed THEN
    RAISE EXCEPTION 'Target Auth account must have a confirmed email';
  END IF;

  SELECT COUNT(*) INTO existing_super_admin_count
  FROM public.platform_administrators
  WHERE administrator_type = 'super'
    AND active = TRUE
    AND revoked_at IS NULL;

  IF existing_super_admin_count > 0 THEN
    RAISE EXCEPTION 'Bootstrap refused: an active super administrator already exists';
  END IF;

  INSERT INTO public.platform_administrators (
    user_id, administrator_type, active, granted_by, granted_at,
    revoked_at, notes
  ) VALUES (
    target_user_id, 'super', TRUE, NULL, NOW(), NULL,
    'Initial super-administrator bootstrap'
  )
  ON CONFLICT (user_id) DO UPDATE
  SET administrator_type = 'super',
      active = TRUE,
      granted_by = NULL,
      granted_at = NOW(),
      revoked_at = NULL,
      notes = 'Initial super-administrator bootstrap',
      updated_at = NOW();

  IF NOT EXISTS (
    SELECT 1 FROM public.platform_administrators
    WHERE user_id = target_user_id
      AND administrator_type = 'super'
      AND active = TRUE
      AND revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Initial super-administrator provisioning failed';
  END IF;

  INSERT INTO public.platform_audit_events (
    actor_user_id, action, entity_type, entity_id, metadata
  ) VALUES (
    NULL,
    'initial_super_admin_bootstrapped',
    'platform_administrator',
    target_user_id::TEXT,
    jsonb_build_object('bootstrap', TRUE, 'authorized_by', 'database_operator')
  );
END $$;

COMMIT;
