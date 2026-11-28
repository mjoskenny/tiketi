-- Organisation contact details are kept separate from the user's personal profile.
ALTER TABLE public.organizers
  ADD COLUMN IF NOT EXISTS organization_email TEXT,
  ADD COLUMN IF NOT EXISTS country TEXT,
  ADD COLUMN IF NOT EXISTS address TEXT;

CREATE INDEX IF NOT EXISTS organizers_user_id_created_at_idx
  ON public.organizers (user_id, created_at);
