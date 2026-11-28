-- Small, server-only projections. Clients continue to authenticate through the API.
CREATE SCHEMA IF NOT EXISTS private;

CREATE TABLE public.ranking_account_eligibility (
    player_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
    eligible boolean NOT NULL
);
ALTER TABLE public.ranking_account_eligibility ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ranking_account_eligibility FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.ranking_account_eligibility TO service_role;

CREATE FUNCTION private.is_ranking_account_eligible(metadata jsonb)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = '' AS $$
    SELECT COALESCE(metadata->'access_disabled', 'false'::jsonb) <> 'true'::jsonb
      AND CASE
        WHEN metadata->>'role' IN ('admin', 'mod', 'user', 'guest')
          THEN metadata->>'role' <> 'guest'
        WHEN jsonb_typeof(metadata->'roles') = 'array' THEN
          (metadata->'roles' ? 'admin') OR (metadata->'roles' ? 'mod')
          OR NOT (metadata->'roles' ? 'guest')
        ELSE true
      END;
$$;
REVOKE ALL ON FUNCTION private.is_ranking_account_eligible(jsonb) FROM PUBLIC, anon, authenticated;

INSERT INTO public.ranking_account_eligibility (player_id, eligible)
SELECT id, private.is_ranking_account_eligible(raw_app_meta_data) FROM auth.users;

CREATE FUNCTION private.sync_ranking_account_eligibility()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
    INSERT INTO public.ranking_account_eligibility (player_id, eligible)
    VALUES (NEW.id, private.is_ranking_account_eligible(NEW.raw_app_meta_data))
    ON CONFLICT (player_id) DO UPDATE SET eligible = EXCLUDED.eligible
    WHERE ranking_account_eligibility.eligible IS DISTINCT FROM EXCLUDED.eligible;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION private.sync_ranking_account_eligibility() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER sync_ranking_account_eligibility
AFTER INSERT OR UPDATE OF raw_app_meta_data ON auth.users
FOR EACH ROW EXECUTE FUNCTION private.sync_ranking_account_eligibility();

-- A transaction only advances each affected session once, even for a bulk round commit.
ALTER TABLE public.sessions ADD COLUMN statistics_revision bigint NOT NULL DEFAULT txid_current();
CREATE TABLE public.statistics_session_forms (
    session_id uuid PRIMARY KEY REFERENCES public.sessions(id) ON DELETE CASCADE,
    statistics_revision bigint NOT NULL,
    baseline_revision text NOT NULL,
    payload_version integer NOT NULL,
    payload jsonb NOT NULL
);
ALTER TABLE public.statistics_session_forms ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.statistics_session_forms FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.statistics_session_forms TO service_role;
CREATE FUNCTION private.bump_statistics_session_revision()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
    old_session uuid;
    new_session uuid;
BEGIN
    IF TG_TABLE_NAME = 'sessions' THEN
        NEW.statistics_revision := txid_current();
        RETURN NEW;
    ELSIF TG_TABLE_NAME = 'session_matches' THEN
        IF TG_OP <> 'INSERT' THEN old_session := OLD.session_id; END IF;
        IF TG_OP <> 'DELETE' THEN new_session := NEW.session_id; END IF;
    ELSE
        IF TG_OP <> 'INSERT' THEN
            SELECT session_id INTO old_session FROM public.session_matches WHERE id = OLD.match_id;
        END IF;
        IF TG_OP <> 'DELETE' THEN
            SELECT session_id INTO new_session FROM public.session_matches WHERE id = NEW.match_id;
        END IF;
    END IF;
    UPDATE public.sessions SET statistics_revision = txid_current()
    WHERE id IN (old_session, new_session) AND statistics_revision <> txid_current();
    RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION private.bump_statistics_session_revision() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER statistics_session_revision
BEFORE UPDATE OF status, created_at, completed_at, player_count ON public.sessions
FOR EACH ROW EXECUTE FUNCTION private.bump_statistics_session_revision();
CREATE TRIGGER statistics_match_revision AFTER INSERT OR UPDATE OR DELETE ON public.session_matches
FOR EACH ROW EXECUTE FUNCTION private.bump_statistics_session_revision();
CREATE TRIGGER statistics_history_revision AFTER INSERT OR UPDATE OR DELETE ON public.match_elo_history
FOR EACH ROW EXECUTE FUNCTION private.bump_statistics_session_revision();
CREATE TRIGGER statistics_snapshot_revision AFTER INSERT OR UPDATE OR DELETE ON public.elo_snapshots
FOR EACH ROW EXECUTE FUNCTION private.bump_statistics_session_revision();

-- Preserve the existing doubles baseline semantics without transferring all old snapshots.
CREATE FUNCTION public.get_statistics_form_baselines(p_session_id uuid)
RETURNS TABLE(player_id uuid, elo numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT DISTINCT ON (e.player_id) e.player_id, e.elo
    FROM public.elo_snapshots e
    JOIN public.session_matches m ON m.id = e.match_id
    JOIN public.sessions s ON s.id = m.session_id
    JOIN public.sessions target ON target.id = p_session_id
    WHERE s.status = 'completed' AND m.status = 'completed' AND m.match_type = 'doubles'
      AND e.elo IS NOT NULL
      AND (s.created_at, s.id) < (target.created_at, target.id)
      AND EXISTS (
          SELECT 1 FROM public.session_matches current_match
          WHERE current_match.session_id = p_session_id AND current_match.match_type = 'doubles'
            AND current_match.player_ids @> jsonb_build_array(e.player_id::text)
      )
    ORDER BY e.player_id, s.created_at DESC, s.id DESC, m.round_number DESC, m.match_order DESC, m.id DESC;
$$;
REVOKE ALL ON FUNCTION public.get_statistics_form_baselines(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_statistics_form_baselines(uuid) TO service_role;

CREATE INDEX IF NOT EXISTS statistics_completed_sessions_order
ON public.sessions (created_at, id) WHERE status = 'completed';
CREATE INDEX IF NOT EXISTS statistics_session_matches_summary
ON public.session_matches (session_id, round_number) INCLUDE (match_type, status);

-- One request per cold aggregate; JSON aggregation has no PostgREST row-page cap.
CREATE FUNCTION public.get_statistics_session_form_input(p_session_id uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT jsonb_build_object(
        'matches', COALESCE((SELECT jsonb_agg(to_jsonb(m)) FROM (
            SELECT id, session_id, match_type, round_number, match_order, player_ids,
                team_1_id, team_2_id, team1_score, team2_score
            FROM public.session_matches WHERE session_id = p_session_id AND status = 'completed'
        ) m), '[]'::jsonb),
        'history', COALESCE((SELECT jsonb_agg(to_jsonb(h)) FROM public.match_elo_history h
            JOIN public.session_matches m ON m.id = h.match_id WHERE m.session_id = p_session_id), '[]'::jsonb),
        'snapshots', COALESCE((SELECT jsonb_agg(to_jsonb(e)) FROM public.elo_snapshots e
            JOIN public.session_matches m ON m.id = e.match_id WHERE m.session_id = p_session_id), '[]'::jsonb),
        'baselines', COALESCE((SELECT jsonb_agg(to_jsonb(b)) FROM public.get_statistics_form_baselines(p_session_id) b), '[]'::jsonb)
    );
$$;
REVOKE ALL ON FUNCTION public.get_statistics_session_form_input(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_statistics_session_form_input(uuid) TO service_role;

CREATE FUNCTION public.get_statistics_session_form_inputs(p_session_ids uuid[])
RETURNS TABLE(session_id uuid, inputs jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT s.id, public.get_statistics_session_form_input(s.id)
    FROM public.sessions s
    WHERE s.status = 'completed' AND s.id = ANY(p_session_ids)
    ORDER BY s.created_at, s.id LIMIT 100;
$$;
REVOKE ALL ON FUNCTION public.get_statistics_session_form_inputs(uuid[]) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_statistics_session_form_inputs(uuid[]) TO service_role;

-- Bound sessions first; only aggregate matches for the requested page.
CREATE FUNCTION public.get_session_list_summaries(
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
    SELECT s.id, s.player_count::integer, s.created_at, s.completed_at, s.status::text,
        COALESCE(counts.total_rounds, 0),
        CASE WHEN s.status = 'active' THEN COALESCE(counts.pending_round, NULLIF(counts.total_rounds, 0), 1) END,
        counts.singles, counts.doubles, counts.completed_singles, counts.completed_doubles,
        s.best_player_id, COALESCE(NULLIF(best.display_name, ''), s.best_player_display_name), best.avatar_url, s.best_player_delta::numeric,
        s.worst_player_id, COALESCE(NULLIF(worst.display_name, ''), s.worst_player_display_name), worst.avatar_url, s.worst_player_delta::numeric
    FROM (
        SELECT * FROM public.sessions
        WHERE p_status IS NULL OR sessions.status::text = p_status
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
REVOKE ALL ON FUNCTION public.get_session_list_summaries(integer, integer, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_session_list_summaries(integer, integer, text) TO service_role;
