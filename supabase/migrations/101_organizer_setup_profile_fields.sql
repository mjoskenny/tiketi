-- Persist the organization setup profile on approved organizations and allow
-- applicants to upload their own application media before approval.

ALTER TABLE public.organizers
  ADD COLUMN IF NOT EXISTS category TEXT,
  ADD COLUMN IF NOT EXISTS currency TEXT NOT NULL DEFAULT 'BIF',
  ADD COLUMN IF NOT EXISTS background_image_url TEXT,
  ADD COLUMN IF NOT EXISTS supporting_images JSONB NOT NULL DEFAULT '[]'::jsonb,
  ADD COLUMN IF NOT EXISTS organization_video_url TEXT,
  ADD COLUMN IF NOT EXISTS visibility TEXT NOT NULL DEFAULT 'public';

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'organizers_visibility_check'
      AND conrelid = 'public.organizers'::regclass
  ) THEN
    ALTER TABLE public.organizers
      ADD CONSTRAINT organizers_visibility_check
      CHECK (visibility IN ('public', 'private'));
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'organizers_supporting_images_array_check'
      AND conrelid = 'public.organizers'::regclass
  ) THEN
    ALTER TABLE public.organizers
      ADD CONSTRAINT organizers_supporting_images_array_check
      CHECK (jsonb_typeof(supporting_images) = 'array');
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS organizers_public_visibility_idx
  ON public.organizers (visibility, created_at DESC);

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'organizer-application-media',
  'organizer-application-media',
  TRUE,
  5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif']
)
ON CONFLICT (id) DO UPDATE SET
  public = TRUE,
  file_size_limit = 5242880,
  allowed_mime_types = ARRAY['image/jpeg', 'image/png', 'image/webp', 'image/gif'];

DROP POLICY IF EXISTS "Public can view organizer application media" ON storage.objects;
CREATE POLICY "Public can view organizer application media"
ON storage.objects FOR SELECT
USING (bucket_id = 'organizer-application-media');

DROP POLICY IF EXISTS "Applicants can upload organizer application media" ON storage.objects;
CREATE POLICY "Applicants can upload organizer application media"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'organizer-application-media'
  AND (storage.foldername(name))[1] = auth.uid()::text
  AND (storage.foldername(name))[2] = 'applications'
);

DROP POLICY IF EXISTS "Applicants can delete organizer application media" ON storage.objects;
CREATE POLICY "Applicants can delete organizer application media"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'organizer-application-media'
  AND (storage.foldername(name))[1] = auth.uid()::text
  AND (storage.foldername(name))[2] = 'applications'
);

-- The existing public read policy exposed every organization. Keep owner and
-- platform-admin access through their existing policies, while honoring the
-- visibility selected in the organization setup form for public discovery.
DROP POLICY IF EXISTS "organizers_public_read" ON public.organizers;
CREATE POLICY "organizers_public_read"
ON public.organizers FOR SELECT
USING (visibility = 'public');

CREATE OR REPLACE FUNCTION public.sync_organizer_setup_profile_from_application()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  setup_data JSONB := COALESCE(NEW.application_data->'organization_setup', '{}'::jsonb);
BEGIN
  IF NEW.status = 'approved' AND NEW.organizer_id IS NOT NULL THEN
    UPDATE public.organizers
    SET logo_url = COALESCE(NULLIF(NEW.logo_url, ''), logo_url),
        category = COALESCE(NULLIF(setup_data->>'category', ''), category),
        currency = COALESCE(NULLIF(setup_data->>'currency', ''), currency),
        background_image_url = COALESCE(NULLIF(setup_data->'background_image'->>'url', ''), background_image_url),
        supporting_images = CASE
          WHEN jsonb_typeof(setup_data->'supporting_images') = 'array' THEN setup_data->'supporting_images'
          ELSE supporting_images
        END,
        organization_video_url = NULLIF(setup_data->>'organization_video_url', ''),
        visibility = CASE WHEN setup_data->>'visibility' IN ('public', 'private') THEN setup_data->>'visibility' ELSE visibility END
    WHERE id = NEW.organizer_id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sync_organizer_setup_profile_from_application ON public.organizer_applications;
CREATE TRIGGER sync_organizer_setup_profile_from_application
AFTER INSERT OR UPDATE OF status, organizer_id, application_data, logo_url
ON public.organizer_applications
FOR EACH ROW
EXECUTE FUNCTION public.sync_organizer_setup_profile_from_application();

-- Applicants keep registration certificates private and can upload them under
-- their authenticated user ID before an organizer account exists.
DROP POLICY IF EXISTS "Private organizer verification documents owner read" ON storage.objects;
CREATE POLICY "Private organizer verification documents owner read"
ON storage.objects FOR SELECT TO authenticated
USING (
  bucket_id = 'organizer-verification-documents'
  AND (
    public.is_super_admin()
    OR EXISTS (
      SELECT 1 FROM public.organizers o
      WHERE o.id::text = (storage.foldername(name))[1]
        AND o.user_id = auth.uid()
    )
    OR ((storage.foldername(name))[1] = auth.uid()::text AND (storage.foldername(name))[2] = 'applications')
  )
);

DROP POLICY IF EXISTS "Private organizer verification documents owner upload" ON storage.objects;
CREATE POLICY "Private organizer verification documents owner upload"
ON storage.objects FOR INSERT TO authenticated
WITH CHECK (
  bucket_id = 'organizer-verification-documents'
  AND (
    EXISTS (
      SELECT 1 FROM public.organizers o
      WHERE o.id::text = (storage.foldername(name))[1]
        AND o.user_id = auth.uid()
    )
    OR (
      (storage.foldername(name))[1] = auth.uid()::text
      AND (storage.foldername(name))[2] = 'applications'
      AND COALESCE((metadata->>'size')::BIGINT, 0) <= 5242880
    )
  )
);

DROP POLICY IF EXISTS "Private organizer verification documents owner delete" ON storage.objects;
CREATE POLICY "Private organizer verification documents owner delete"
ON storage.objects FOR DELETE TO authenticated
USING (
  bucket_id = 'organizer-verification-documents'
  AND (
    EXISTS (
      SELECT 1 FROM public.organizers o
      WHERE o.id::text = (storage.foldername(name))[1]
        AND o.user_id = auth.uid()
    )
    OR ((storage.foldername(name))[1] = auth.uid()::text AND (storage.foldername(name))[2] = 'applications')
  )
);
