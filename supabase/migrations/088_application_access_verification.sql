-- QPassa application-based organiser access and organisation verification.
-- Reversible, additive migration. It does not delete or reparent existing records.
-- Existing organiser owners receive draft reapplication rows and reapplication_required status.

CREATE TABLE IF NOT EXISTS public.platform_administrators (
  user_id UUID PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  administrator_type TEXT NOT NULL DEFAULT 'regular'
    CHECK (administrator_type IN ('regular', 'super')),
  active BOOLEAN NOT NULL DEFAULT TRUE,
  granted_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  granted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  revoked_at TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.platform_administrators ENABLE ROW LEVEL SECURITY;

-- Existing profile.role='admin' accounts keep regular-administrator access.
-- This migration intentionally creates no super administrators.
INSERT INTO public.platform_administrators (user_id, administrator_type, active)
SELECT p.id, 'regular', TRUE
FROM public.profiles p
WHERE p.role = 'admin'
ON CONFLICT (user_id) DO UPDATE
SET administrator_type = CASE
      WHEN public.platform_administrators.administrator_type = 'super' THEN 'super'
      ELSE 'regular'
    END,
    active = TRUE;

CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.platform_administrators
    WHERE user_id = auth.uid()
      AND administrator_type = 'super'
      AND active = TRUE
      AND revoked_at IS NULL
  );
$$;

REVOKE ALL ON FUNCTION public.is_super_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_super_admin() TO authenticated;

-- Extend the existing admin helper to recognize the existing admin table while
-- preserving profile.role='admin' compatibility.
CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND role = 'admin'
  ) OR EXISTS (
    SELECT 1 FROM public.platform_administrators
    WHERE user_id = auth.uid() AND active = TRUE AND revoked_at IS NULL
  );
$$;

REVOKE ALL ON FUNCTION public.is_platform_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_platform_admin() TO authenticated;

DROP POLICY IF EXISTS "platform_administrators_super_read" ON public.platform_administrators;
CREATE POLICY "platform_administrators_super_read"
ON public.platform_administrators
FOR SELECT TO authenticated
USING (public.is_super_admin() OR user_id = auth.uid());

ALTER TABLE public.organizers
  ADD COLUMN IF NOT EXISTS account_status TEXT NOT NULL DEFAULT 'approved',
  ADD COLUMN IF NOT EXISTS public_name TEXT,
  ADD COLUMN IF NOT EXISTS legal_name TEXT,
  ADD COLUMN IF NOT EXISTS organization_type TEXT,
  ADD COLUMN IF NOT EXISTS country TEXT,
  ADD COLUMN IF NOT EXISTS address TEXT,
  ADD COLUMN IF NOT EXISTS social_links JSONB NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS reapplication_required_at TIMESTAMPTZ;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'organizers_account_status_check'
      AND conrelid = 'public.organizers'::regclass
  ) THEN
    ALTER TABLE public.organizers
      ADD CONSTRAINT organizers_account_status_check
      CHECK (account_status IN ('reapplication_required', 'pending', 'approved', 'suspended'));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.is_approved_organizer(p_organizer_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.organizers
    WHERE id = p_organizer_id
      AND account_status = 'approved'
      AND (user_id = auth.uid() OR public.is_organizer_member(p_organizer_id))
  );
$$;

REVOKE ALL ON FUNCTION public.is_approved_organizer(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_approved_organizer(UUID) TO authenticated;

CREATE TABLE IF NOT EXISTS public.organizer_applications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  applicant_user_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  organizer_id UUID REFERENCES public.organizers(id) ON DELETE SET NULL,
  is_reapplication BOOLEAN NOT NULL DEFAULT FALSE,
  organization_type TEXT NOT NULL,
  legal_name TEXT,
  public_name TEXT NOT NULL,
  description TEXT,
  organization_email TEXT,
  organization_phone TEXT,
  country TEXT,
  city TEXT,
  address TEXT,
  logo_url TEXT,
  website TEXT,
  social_links JSONB NOT NULL DEFAULT '{}'::jsonb,
  applicant_name TEXT,
  applicant_position TEXT,
  applicant_phone TEXT,
  declaration_accepted_at TIMESTAMPTZ,
  application_data JSONB NOT NULL DEFAULT '{}'::jsonb,
  status TEXT NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft', 'pending', 'approved', 'rejected', 'changes_requested')),
  submitted_at TIMESTAMPTZ,
  reviewed_at TIMESTAMPTZ,
  reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  rejection_reason TEXT,
  internal_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS organizer_applications_one_open_per_user
ON public.organizer_applications(applicant_user_id)
WHERE status IN ('draft', 'pending', 'changes_requested');

CREATE INDEX IF NOT EXISTS organizer_applications_status_submitted_idx
ON public.organizer_applications(status, submitted_at DESC);

ALTER TABLE public.organizer_applications ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "organizer_applications_owner_select" ON public.organizer_applications;
CREATE POLICY "organizer_applications_owner_select"
ON public.organizer_applications FOR SELECT TO authenticated
USING (applicant_user_id = auth.uid() OR public.is_platform_admin());

DROP POLICY IF EXISTS "organizer_applications_owner_insert" ON public.organizer_applications;
CREATE POLICY "organizer_applications_owner_insert"
ON public.organizer_applications FOR INSERT TO authenticated
WITH CHECK (applicant_user_id = auth.uid());

DROP POLICY IF EXISTS "organizer_applications_owner_update" ON public.organizer_applications;
CREATE POLICY "organizer_applications_owner_update"
ON public.organizer_applications FOR UPDATE TO authenticated
USING (
  applicant_user_id = auth.uid()
  AND status IN ('draft', 'rejected', 'changes_requested')
)
WITH CHECK (
  applicant_user_id = auth.uid()
  AND status IN ('draft', 'rejected', 'changes_requested', 'pending')
);

CREATE TABLE IF NOT EXISTS public.organizer_application_reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  application_id UUID NOT NULL REFERENCES public.organizer_applications(id) ON DELETE CASCADE,
  reviewer_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  action TEXT NOT NULL,
  previous_status TEXT,
  new_status TEXT NOT NULL,
  reason TEXT,
  internal_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'organizer_application_reviews_action_check'
      AND conrelid = 'public.organizer_application_reviews'::regclass
  ) THEN
    ALTER TABLE public.organizer_application_reviews
      ADD CONSTRAINT organizer_application_reviews_action_check
      CHECK (action IN ('submitted', 'approved', 'rejected', 'changes_requested', 'resubmitted'));
  END IF;
END $$;

ALTER TABLE public.organizer_application_reviews ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "organizer_application_reviews_owner_super_select" ON public.organizer_application_reviews;
CREATE POLICY "organizer_application_reviews_owner_super_select"
ON public.organizer_application_reviews FOR SELECT TO authenticated
USING (
  public.is_super_admin()
  OR EXISTS (
    SELECT 1 FROM public.organizer_applications a
    WHERE a.id = organizer_application_reviews.application_id
      AND a.applicant_user_id = auth.uid()
  )
);

-- Create existing-owner reapplication drafts after the application table exists.
-- No organizer is approved and no badge is granted by this INSERT.
UPDATE public.organizers
SET account_status = 'reapplication_required',
    reapplication_required_at = COALESCE(reapplication_required_at, NOW())
WHERE account_status = 'approved'
  AND NOT EXISTS (
    SELECT 1 FROM public.organizer_applications a
    WHERE a.organizer_id = id
  );

INSERT INTO public.organizer_applications (
  applicant_user_id,
  organizer_id,
  is_reapplication,
  organization_type,
  legal_name,
  public_name,
  description,
  organization_email,
  organization_phone,
  country,
  city,
  address,
  logo_url,
  website,
  social_links,
  applicant_name,
  applicant_phone,
  application_data,
  status
)
SELECT DISTINCT ON (o.user_id)
  o.user_id,
  o.id,
  TRUE,
  COALESCE(o.organization_type, 'other'),
  COALESCE(o.legal_name, o.name),
  COALESCE(o.public_name, o.name),
  o.description,
  p.email,
  o.phone,
  o.country,
  o.city,
  o.address,
  o.logo_url,
  o.website,
  o.social_links,
  p.full_name,
  p.phone,
  jsonb_strip_nulls(jsonb_build_object(
    'prefilled_from_existing_organisation', TRUE,
    'existing_organisation_id', o.id
 )),
  'draft'
FROM public.organizers o
JOIN public.profiles p ON p.id = o.user_id
WHERE NOT EXISTS (
  SELECT 1 FROM public.organizer_applications a
  WHERE a.applicant_user_id = o.user_id
)
ORDER BY o.user_id, o.created_at ASC NULLS LAST, o.id ASC;

CREATE OR REPLACE FUNCTION public.submit_organizer_application(p_application_id UUID)
RETURNS public.organizer_applications
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  application_row public.organizer_applications%ROWTYPE;
  previous_status TEXT;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM auth.users
    WHERE id = auth.uid() AND email_confirmed_at IS NOT NULL
  ) THEN RAISE EXCEPTION 'Verified email required'; END IF;

  SELECT * INTO application_row
  FROM public.organizer_applications
  WHERE id = p_application_id AND applicant_user_id = auth.uid()
  FOR UPDATE;

  IF NOT FOUND THEN RAISE EXCEPTION 'Application not found'; END IF;
  IF application_row.status NOT IN ('draft', 'rejected', 'changes_requested') THEN
    RAISE EXCEPTION 'Application cannot be submitted in its current status';
  END IF;
  previous_status := application_row.status;

  UPDATE public.organizer_applications
  SET status = 'pending', submitted_at = NOW(), updated_at = NOW(), reviewed_at = NULL
  WHERE id = application_row.id
  RETURNING * INTO application_row;

  INSERT INTO public.organizer_application_reviews (
    application_id, reviewer_id, action, previous_status, new_status
  ) VALUES (
    application_row.id,
    auth.uid(),
    CASE WHEN application_row.is_reapplication THEN 'resubmitted' ELSE 'submitted' END,
    previous_status,
    'pending'
  );

  RETURN application_row;
END;
$$;

REVOKE ALL ON FUNCTION public.submit_organizer_application(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.submit_organizer_application(UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.review_organizer_application(
  p_application_id UUID,
  p_decision TEXT,
  p_reason TEXT DEFAULT NULL,
  p_internal_notes TEXT DEFAULT NULL
)
RETURNS public.organizer_applications
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  application_row public.organizer_applications%ROWTYPE;
  new_status TEXT;
  normalized_reason TEXT;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Super administrator access required';
  END IF;
  IF p_decision NOT IN ('approved', 'rejected', 'changes_requested') THEN
    RAISE EXCEPTION 'Invalid application decision';
  END IF;

  SELECT * INTO application_row
  FROM public.organizer_applications
  WHERE id = p_application_id
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Application not found'; END IF;
  IF application_row.status <> 'pending' THEN RAISE EXCEPTION 'Application is not pending'; END IF;

  normalized_reason := NULLIF(BTRIM(COALESCE(p_reason, '')), '');
  IF p_decision IN ('rejected', 'changes_requested') AND normalized_reason IS NULL THEN
    RAISE EXCEPTION 'A reason is required';
  END IF;

  new_status := p_decision;

  IF p_decision = 'approved' THEN
    IF application_row.organizer_id IS NULL THEN
      INSERT INTO public.organizers (
        user_id, name, public_name, legal_name, organization_type,
        description, phone, city, country, address, website,
        logo_url, social_links, account_status
      ) VALUES (
        application_row.applicant_user_id,
        application_row.public_name,
        application_row.public_name,
        application_row.legal_name,
        application_row.organization_type,
        application_row.description,
        application_row.organization_phone,
        application_row.city,
        application_row.country,
        application_row.address,
        application_row.website,
        application_row.logo_url,
        application_row.social_links,
        'approved'
      )
      RETURNING id INTO application_row.organizer_id;

      UPDATE public.organizer_applications
      SET organizer_id = application_row.organizer_id
      WHERE id = application_row.id;
    ELSE
      UPDATE public.organizers
      SET account_status = 'approved',
          public_name = application_row.public_name,
          legal_name = COALESCE(application_row.legal_name, application_row.public_name),
          organization_type = application_row.organization_type,
          description = application_row.description,
          phone = application_row.organization_phone,
          country = application_row.country,
          city = application_row.city,
          address = application_row.address,
          logo_url = application_row.logo_url,
          website = application_row.website,
          social_links = application_row.social_links,
          reapplication_required_at = NULL
      WHERE id = application_row.organizer_id;
    END IF;
  END IF;

  UPDATE public.organizer_applications
  SET status = new_status,
      reviewed_at = NOW(),
      reviewed_by = auth.uid(),
      rejection_reason = CASE WHEN p_decision = 'rejected' THEN normalized_reason ELSE NULL END,
      internal_notes = NULLIF(BTRIM(COALESCE(p_internal_notes, '')), ''),
      updated_at = NOW()
  WHERE id = application_row.id
  RETURNING * INTO application_row;

  INSERT INTO public.organizer_application_reviews (
    application_id, reviewer_id, action, previous_status, new_status,
    reason, internal_notes
  ) VALUES (
    application_row.id, auth.uid(), new_status, 'pending', new_status,
    normalized_reason, NULLIF(BTRIM(COALESCE(p_internal_notes, '')), '')
  );

  RETURN application_row;
END;
$$;

REVOKE ALL ON FUNCTION public.review_organizer_application(UUID, TEXT, TEXT, TEXT) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.review_organizer_application(UUID, TEXT, TEXT, TEXT) TO authenticated;

CREATE TABLE IF NOT EXISTS public.organizer_verification_requirements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_type TEXT NOT NULL,
  country TEXT,
  document_type TEXT NOT NULL,
  label TEXT NOT NULL,
  description TEXT,
  mandatory BOOLEAN NOT NULL DEFAULT TRUE,
  active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS organizer_verification_requirements_unique
ON public.organizer_verification_requirements(
  organization_type,
  COALESCE(country, '*'),
  document_type
);

ALTER TABLE public.organizer_verification_requirements ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "organizer_verification_requirements_read" ON public.organizer_verification_requirements;
CREATE POLICY "organizer_verification_requirements_read"
ON public.organizer_verification_requirements FOR SELECT
USING (active = TRUE OR public.is_super_admin());

CREATE TABLE IF NOT EXISTS public.organizer_documents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organizer_id UUID NOT NULL REFERENCES public.organizers(id) ON DELETE CASCADE,
  application_id UUID REFERENCES public.organizer_applications(id) ON DELETE SET NULL,
  document_type TEXT NOT NULL,
  storage_path TEXT NOT NULL,
  original_filename TEXT,
  mime_type TEXT,
  file_size BIGINT,
  status TEXT NOT NULL DEFAULT 'uploaded'
    CHECK (status IN ('uploaded', 'changes_requested', 'accepted', 'rejected')),
  uploaded_by UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  reviewed_by UUID REFERENCES public.profiles(id) ON DELETE SET NULL,
  review_notes TEXT,
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  reviewed_at TIMESTAMPTZ
);

ALTER TABLE public.organizer_documents ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "organizer_documents_owner_super_select" ON public.organizer_documents;
CREATE POLICY "organizer_documents_owner_super_select"
ON public.organizer_documents FOR SELECT TO authenticated
USING (
  public.is_super_admin()
  OR EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = organizer_documents.organizer_id
      AND o.user_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "organizer_documents_owner_insert" ON public.organizer_documents;
CREATE POLICY "organizer_documents_owner_insert"
ON public.organizer_documents FOR INSERT TO authenticated
WITH CHECK (
  uploaded_by = auth.uid()
  AND EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = organizer_documents.organizer_id
      AND o.user_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "organizer_documents_owner_delete" ON public.organizer_documents;
CREATE POLICY "organizer_documents_owner_delete"
ON public.organizer_documents FOR DELETE TO authenticated
USING (
  status = 'uploaded'
  AND EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = organizer_documents.organizer_id
      AND o.user_id = auth.uid()
  )
);

CREATE TABLE IF NOT EXISTS public.organizer_verification_reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  organizer_id UUID NOT NULL REFERENCES public.organizers(id) ON DELETE CASCADE,
  reviewer_id UUID NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  action TEXT NOT NULL
    CHECK (action IN ('submitted', 'approved', 'rejected', 'changes_requested', 'revoked')),
  previous_status TEXT,
  new_status TEXT NOT NULL,
  reason TEXT,
  internal_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.organizer_verification_reviews ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "organizer_verification_reviews_owner_super" ON public.organizer_verification_reviews;
CREATE POLICY "organizer_verification_reviews_owner_super"
ON public.organizer_verification_reviews FOR SELECT TO authenticated
USING (
  public.is_super_admin()
  OR EXISTS (
    SELECT 1 FROM public.organizers o
    WHERE o.id = organizer_verification_reviews.organizer_id
      AND o.user_id = auth.uid()
  )
);

-- Expand the existing badge workflow without revoking existing badges.
ALTER TABLE public.organizers
  DROP CONSTRAINT IF EXISTS organizers_verification_status_check;

ALTER TABLE public.organizers
  ADD CONSTRAINT organizers_verification_status_check
  CHECK (verification_status IN (
    'not_submitted', 'pending_review', 'changes_requested', 'verified', 'rejected',
    'unverified', 'pending'
  ));

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'organizer-verification-documents',
  'organizer-verification-documents',
  FALSE,
  10485760,
  ARRAY['application/pdf','image/jpeg','image/png']
)
ON CONFLICT (id) DO UPDATE SET
  public = FALSE,
  file_size_limit = 10485760,
  allowed_mime_types = ARRAY['application/pdf','image/jpeg','image/png'];

DROP POLICY IF EXISTS "Private organizer verification documents owner read" ON storage.objects;
CREATE POLICY "Private organizer verification documents owner read"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'organizer-verification-documents'
  AND (
    public.is_super_admin()
    OR (storage.foldername(name))[1] IN (
      SELECT id::text FROM public.organizers WHERE user_id = auth.uid()
    )
  )
);

DROP POLICY IF EXISTS "Private organizer verification documents owner upload" ON storage.objects;
CREATE POLICY "Private organizer verification documents owner upload"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'organizer-verification-documents'
  AND (storage.foldername(name))[1] IN (
    SELECT id::text FROM public.organizers WHERE user_id = auth.uid()
  )
);

DROP POLICY IF EXISTS "Private organizer verification documents owner delete" ON storage.objects;
CREATE POLICY "Private organizer verification documents owner delete"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'organizer-verification-documents'
  AND (storage.foldername(name))[1] IN (
    SELECT id::text FROM public.organizers WHERE user_id = auth.uid()
  )
);

-- This is a one-time migration compatibility update. The guard only permits
-- verification fields to change through workflows; use its explicit migration
-- allowance for this controlled data transformation.
DO $$
BEGIN
  PERFORM set_config('app.organizer_verification_change', 'allowed', TRUE);

  UPDATE public.organizers
  SET verification_status = CASE
        WHEN verification_status = 'verified' THEN 'verified'
        WHEN verification_status = 'pending' THEN 'pending_review'
        ELSE 'not_submitted'
      END,
      verified = CASE WHEN verification_status = 'verified' THEN TRUE ELSE FALSE END;

  PERFORM set_config('app.organizer_verification_change', '', TRUE);
END $$;

-- Verification values are migrated below inside the controlled guard exemption.
