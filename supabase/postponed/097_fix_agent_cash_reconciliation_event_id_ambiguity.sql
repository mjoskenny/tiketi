-- Qualify CTE columns that overlap RETURNS TABLE output parameters in PL/pgSQL.
-- Without qualification, event_id (and agent_user_id) can be ambiguous.
CREATE OR REPLACE FUNCTION public.get_agent_cash_reconciliation(p_organizer_id UUID)
RETURNS TABLE (
  event_id UUID, event_title TEXT, agent_user_id UUID, agent_name TEXT,
  cash_collected INTEGER, cash_handed_over INTEGER, discrepancy INTEGER
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  IF NOT public.can_manage_organizer_agents(p_organizer_id) THEN RAISE EXCEPTION 'Agent management permission required'; END IF;
  RETURN QUERY
  WITH collected AS (
    SELECT o.event_id, s.agent_user_id, SUM(pa.amount)::INTEGER AS amount
    FROM public.payment_attempts pa
    JOIN public.orders o ON o.id = pa.order_id
    JOIN public.agent_sales s ON s.order_id = o.id
    WHERE o.organizer_id = p_organizer_id AND o.status = 'confirmed'
      AND s.status = 'paid' AND pa.provider = 'manual' AND pa.method = 'cash' AND pa.status = 'succeeded'
    GROUP BY o.event_id, s.agent_user_id
  ), handed AS (
    SELECT h.event_id, h.agent_user_id, SUM(h.amount)::INTEGER AS amount
    FROM public.agent_cash_handovers h WHERE h.organizer_id = p_organizer_id
    GROUP BY h.event_id, h.agent_user_id
  ), scopes AS (
    SELECT collected.event_id, collected.agent_user_id FROM collected
    UNION SELECT handed.event_id, handed.agent_user_id FROM handed
  )
  SELECT scopes.event_id, e.title, scopes.agent_user_id,
    COALESCE(NULLIF(BTRIM(p.full_name), ''), p.email, 'Agent'),
    COALESCE(collected.amount, 0), COALESCE(handed.amount, 0),
    COALESCE(collected.amount, 0) - COALESCE(handed.amount, 0)
  FROM scopes
  JOIN public.events e ON e.id = scopes.event_id AND e.organizer_id = p_organizer_id
  JOIN public.profiles p ON p.id = scopes.agent_user_id
  LEFT JOIN collected ON collected.event_id = scopes.event_id AND collected.agent_user_id = scopes.agent_user_id
  LEFT JOIN handed ON handed.event_id = scopes.event_id AND handed.agent_user_id = scopes.agent_user_id
  ORDER BY e.title, p.full_name;
END;
$$;

REVOKE ALL ON FUNCTION public.get_agent_cash_reconciliation(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_agent_cash_reconciliation(UUID) TO authenticated;