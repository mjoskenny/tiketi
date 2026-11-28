-- MANUAL, OPERATOR-ONLY SQL — run only on staging or with explicit production approval.
-- Replace the placeholder with a verified existing auth.users.id.

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'platform_administrators_administrator_type_check'
  ) THEN
    RAISE EXCEPTION 'Migration 091 is required before bootstrap';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'platform_administrators_administrator_type_check'
      AND pg_get_constraintdef(oid) NOT LIKE '%administrator_type = ''admin''%'
  ) THEN
    RAISE EXCEPTION 'Migration 091 is required: legacy regular/super constraint is still active';
  END IF;
END $$;

DO $$
DECLARE
  target_user_id UUID := '061f6063-8137-47ee-8458-18a65caeed2e';
  auth_user_exists BOOLEAN;
  email_confirmed BOOLEAN;
  existing_admin_count INTEGER;
BEGIN
  IF target_user_id = '00000000-0000-0000-0000-000000000000' THEN
    RAISE EXCEPTION 'Set target_user_id to the verified Supabase Auth UUID before running bootstrap';
  END IF;

  SELECT EXISTS (SELECT 1 FROM auth.users WHERE id = target_user_id),
         EXISTS (SELECT 1 FROM auth.users WHERE id = target_user_id AND email_confirmed_at IS NOT NULL)
  INTO auth_user_exists, email_confirmed;

  IF NOT auth_user_exists THEN RAISE EXCEPTION 'Target Auth UUID does not exist'; END IF;
  IF NOT email_confirmed THEN RAISE EXCEPTION 'Target Auth account must have a confirmed email'; END IF;

  SELECT COUNT(*) INTO existing_admin_count
  FROM public.platform_administrators
  WHERE administrator_type = 'admin' AND active = TRUE AND revoked_at IS NULL;

  IF existing_admin_count > 0 THEN
    RAISE EXCEPTION 'Bootstrap refused: an active platform administrator already exists';
  END IF;

  INSERT INTO public.platform_administrators (
    user_id, administrator_type, active, granted_by, granted_at, revoked_at, notes
  ) VALUES (
    target_user_id, 'admin', TRUE, NULL, NOW(), NULL,
    'Initial platform-administrator bootstrap'
  )
  ON CONFLICT (user_id) DO UPDATE
  SET administrator_type = 'admin', active = TRUE, granted_by = NULL,
      granted_at = NOW(), revoked_at = NULL,
      notes = 'Initial platform-administrator bootstrap', updated_at = NOW();

  IF NOT EXISTS (
    SELECT 1 FROM public.platform_administrators
    WHERE user_id = target_user_id AND administrator_type = 'admin'
      AND active = TRUE AND revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Initial platform-administrator provisioning failed';
  END IF;

  INSERT INTO public.platform_audit_events (
    actor_user_id, action, entity_type, entity_id, metadata
  ) VALUES (
    NULL, 'initial_platform_admin_bootstrapped', 'platform_administrator',
    target_user_id::TEXT,
    jsonb_build_object('bootstrap', TRUE, 'authorized_by', 'database_operator')
  );
END $$;

COMMIT;
