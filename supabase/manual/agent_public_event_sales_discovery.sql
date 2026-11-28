-- QPassa attendee-to-agent discovery contract.
-- Review and apply only through the approved staging/deployment process after
-- the assignment and manual-sale schema (093/094 or reviewed equivalents) is
-- verified. This file has NOT been executed against any database.
--
-- Exposes only public profile identity/media plus the event organizer's
-- already-public contact channels. It does not expose agent phone/email,
-- invitation data, assignment permissions/limits, or financial information.
-- This RPC is read-only and never creates an order or confirms payment.

CREATE OR REPLACE FUNCTION public.get_public_event_ticket_agents(
  p_event_id UUID,
  p_ticket_tier_id UUID,
  p_quantity INTEGER DEFAULT 1
)
RETURNS TABLE (
  assignment_id UUID,
  agent_name TEXT,
  agent_username TEXT,
  agent_avatar_url TEXT,
  organizer_name TEXT,
  organizer_phone TEXT,
  organizer_website TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT
    a.id,
    COALESCE(NULLIF(BTRIM(pp.full_name), ''), NULLIF(BTRIM(pp.username), '')),
    NULLIF(BTRIM(pp.username), ''),
    COALESCE(pp.profile_image, pp.avatar_url),
    o.name,
    NULLIF(BTRIM(o.phone), ''),
    NULLIF(BTRIM(o.website), '')
  FROM public.agent_assignments AS a
  JOIN public.events AS e
    ON e.id = a.event_id
   AND e.organizer_id = a.organizer_id
  JOIN public.organizers AS o
    ON o.id = a.organizer_id
  JOIN public.public_profiles AS pp
    ON pp.id = a.user_id
  JOIN public.ticket_tiers AS t
    ON t.id = p_ticket_tier_id
   AND t.event_id = e.id
  JOIN public.platform_settings AS settings
    ON settings.id = TRUE
  WHERE p_event_id IS NOT NULL
    AND p_ticket_tier_id IS NOT NULL
    AND p_quantity BETWEEN 1 AND 10
    AND e.id = p_event_id
    AND e.status = 'published'
    AND public.is_approved_organizer(e.organizer_id)
    AND (COALESCE(e.end_date, e.date)
      + COALESCE(e.end_time, e.time, TIME '23:59:59')) >= NOW()
    AND settings.ticket_sales_enabled = TRUE
    AND t.price > 0
    AND (t.expires_at IS NULL OR t.expires_at >= CURRENT_DATE)
    AND t.sold + p_quantity * GREATEST(1, COALESCE(t.group_size, 1)) <= t.quantity
    AND a.status = 'active'
    AND a.can_sell = TRUE
    AND a.starts_at <= NOW()
    AND (a.ends_at IS NULL OR a.ends_at > NOW())
    AND (a.allow_all_ticket_types OR p_ticket_tier_id = ANY(a.ticket_tier_ids))
    AND (NULLIF(BTRIM(pp.full_name), '') IS NOT NULL
      OR NULLIF(BTRIM(pp.username), '') IS NOT NULL)
  ORDER BY COALESCE(NULLIF(BTRIM(pp.full_name), ''), pp.username), a.id;
$$;

REVOKE ALL ON FUNCTION public.get_public_event_ticket_agents(UUID, UUID, INTEGER)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_public_event_ticket_agents(UUID, UUID, INTEGER)
  TO anon, authenticated;