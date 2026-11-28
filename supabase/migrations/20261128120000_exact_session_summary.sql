CREATE FUNCTION public.get_filtered_session_summaries(
    p_limit integer DEFAULT 30,
    p_offset integer DEFAULT 0,
    p_status text DEFAULT NULL,
    p_session_id uuid DEFAULT NULL
)
RETURNS TABLE (
    id uuid, player_count integer, created_at timestamptz, completed_at timestamptz,
    status text, total_rounds integer, current_round integer,
    singles_match_count bigint, doubles_match_count bigint,
    completed_singles_match_count bigint, completed_doubles_match_count bigint,
    best_player_id uuid, best_player_display_name text, best_player_avatar text, best_player_delta numeric,
    worst_player_id uuid, worst_player_display_name text, worst_player_avatar text, worst_player_delta numeric
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT s.id, s.player_count::integer, s.created_at, s.completed_at, s.status::text,
        COALESCE(counts.total_rounds, 0),
        CASE WHEN s.status = 'active' THEN COALESCE(counts.pending_round, NULLIF(counts.total_rounds, 0), 1) END,
        counts.singles, counts.doubles, counts.completed_singles, counts.completed_doubles,
        s.best_player_id, COALESCE(NULLIF(best.display_name, ''), s.best_player_display_name), best.avatar_url, s.best_player_delta::numeric,
        s.worst_player_id, COALESCE(NULLIF(worst.display_name, ''), s.worst_player_display_name), worst.avatar_url, s.worst_player_delta::numeric
    FROM (
        SELECT * FROM public.sessions
        WHERE (p_status IS NULL OR sessions.status::text = p_status)
          AND (p_session_id IS NULL OR sessions.id = p_session_id)
        ORDER BY created_at DESC, id DESC
        LIMIT LEAST(GREATEST(p_limit, 1), 100) OFFSET GREATEST(p_offset, 0)
    ) s
    LEFT JOIN public.profiles best ON best.id = s.best_player_id
    LEFT JOIN public.profiles worst ON worst.id = s.worst_player_id
    CROSS JOIN LATERAL (
        SELECT MAX(m.round_number)::integer AS total_rounds,
            MIN(m.round_number) FILTER (WHERE m.status IS DISTINCT FROM 'completed')::integer AS pending_round,
            COUNT(*) FILTER (WHERE m.match_type = 'singles') AS singles,
            COUNT(*) FILTER (WHERE m.match_type = 'doubles') AS doubles,
            COUNT(*) FILTER (WHERE m.match_type = 'singles' AND m.status = 'completed') AS completed_singles,
            COUNT(*) FILTER (WHERE m.match_type = 'doubles' AND m.status = 'completed') AS completed_doubles
        FROM public.session_matches m WHERE m.session_id = s.id
    ) counts
    ORDER BY s.created_at DESC, s.id DESC;
$$;
REVOKE ALL ON FUNCTION public.get_filtered_session_summaries(integer, integer, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_filtered_session_summaries(integer, integer, text, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.get_session_list_summaries(
    p_limit integer DEFAULT 30,
    p_offset integer DEFAULT 0,
    p_status text DEFAULT NULL
)
RETURNS TABLE (
    id uuid, player_count integer, created_at timestamptz, completed_at timestamptz,
    status text, total_rounds integer, current_round integer,
    singles_match_count bigint, doubles_match_count bigint,
    completed_singles_match_count bigint, completed_doubles_match_count bigint,
    best_player_id uuid, best_player_display_name text, best_player_avatar text, best_player_delta numeric,
    worst_player_id uuid, worst_player_display_name text, worst_player_avatar text, worst_player_delta numeric
)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT * FROM public.get_filtered_session_summaries(p_limit, p_offset, p_status, NULL);
$$;
