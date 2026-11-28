CREATE INDEX IF NOT EXISTS match_history_player1_recent
    ON public.match_elo_history (player1_id, created_at DESC, match_id DESC);
CREATE INDEX IF NOT EXISTS match_history_player2_recent
    ON public.match_elo_history (player2_id, created_at DESC, match_id DESC);

-- Auth metadata supplies the same display fallback as the account directory
-- for members who have never edited their profile.
CREATE VIEW private.club_account_identities AS
    SELECT u.id, u.email,
           COALESCE(NULLIF(p.display_name, ''), NULLIF(u.raw_user_meta_data->>'display_name', ''),
                    NULLIF(u.raw_user_meta_data->>'name', ''), NULLIF(u.raw_user_meta_data->>'full_name', ''),
                    NULLIF(split_part(u.email, '@', 1), ''), 'User') AS name,
           COALESCE(NULLIF(p.avatar_url, ''), NULLIF(trim(u.raw_user_meta_data->>'avatar_url_google'), ''),
                    NULLIF(trim(u.raw_user_meta_data->>'picture'), '')) AS avatar
    FROM auth.users u
    LEFT JOIN public.profiles p ON p.id = u.id
    WHERE (u.raw_app_meta_data->'access_disabled') IS DISTINCT FROM 'true'::jsonb;
REVOKE ALL ON private.club_account_identities FROM PUBLIC, anon, authenticated;
GRANT USAGE ON SCHEMA private TO service_role;
GRANT SELECT ON private.club_account_identities TO service_role;

CREATE FUNCTION public.get_activity_identities()
RETURNS TABLE (id uuid, name text, avatar text, email text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT u.id, u.name, u.avatar, u.email::text FROM private.club_account_identities u ORDER BY u.id;
$$;
REVOKE ALL ON FUNCTION public.get_activity_identities() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_activity_identities() TO service_role;

CREATE FUNCTION public.get_session_picker_players()
RETURNS TABLE (id uuid, name text, avatar text)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
    SELECT u.id, u.name, u.avatar
    FROM private.club_account_identities u
    JOIN public.ranking_account_eligibility e ON e.player_id = u.id
    LEFT JOIN public.player_ratings r ON r.player_id = u.id
    WHERE e.eligible
    ORDER BY COALESCE(r.matches_played, 0) DESC, u.name, u.id;
$$;
REVOKE ALL ON FUNCTION public.get_session_picker_players() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_session_picker_players() TO service_role;
