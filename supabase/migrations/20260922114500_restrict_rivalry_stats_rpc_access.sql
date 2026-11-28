-- CREATE OR REPLACE preserves existing function ACLs. Explicitly remove the
-- historical direct grants because this SECURITY DEFINER RPC is server-only.
REVOKE ALL ON FUNCTION public.get_rivalry_pair_stats(INTEGER)
	FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_rivalry_pair_stats(INTEGER) TO service_role;
