-- Supabase default privileges can grant EXECUTE directly to API roles.
-- Revoking PUBLIC alone does not remove those grants. Round settlement and
-- effects claiming are server-only operations, after API authorization.
REVOKE ALL ON FUNCTION public.commit_atomic_elo_round(
  uuid, integer, uuid, uuid, jsonb, jsonb, boolean
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.commit_atomic_elo_round_with_effects(
  uuid, integer, uuid, uuid, jsonb, jsonb, boolean, jsonb
) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.claim_next_round_effects(uuid)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.commit_atomic_elo_round(
  uuid, integer, uuid, uuid, jsonb, jsonb, boolean
) TO service_role;
GRANT EXECUTE ON FUNCTION public.commit_atomic_elo_round_with_effects(
  uuid, integer, uuid, uuid, jsonb, jsonb, boolean, jsonb
) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_next_round_effects(uuid)
  TO service_role;
