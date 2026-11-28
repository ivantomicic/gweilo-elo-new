-- Run on a disposable PostgreSQL database only.
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE ROLE service_role BYPASSRLS;
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, raw_app_meta_data jsonb);
CREATE TABLE public.profiles (id uuid PRIMARY KEY, display_name text, avatar_url text);
CREATE TABLE public.sessions (
    id uuid PRIMARY KEY, player_count integer, created_at timestamptz, completed_at timestamptz,
    status text, best_player_id uuid, best_player_display_name text, best_player_delta numeric,
    worst_player_id uuid, worst_player_display_name text, worst_player_delta numeric
);
CREATE TABLE public.session_matches (
    id uuid PRIMARY KEY, session_id uuid REFERENCES public.sessions(id), match_type text,
    round_number integer, match_order integer, status text, player_ids jsonb,
    team_1_id uuid, team_2_id uuid, team1_score integer, team2_score integer
);
CREATE TABLE public.match_elo_history (match_id uuid REFERENCES public.session_matches(id));
CREATE TABLE public.elo_snapshots (
    match_id uuid REFERENCES public.session_matches(id), player_id uuid, elo numeric,
    matches_played integer
);

INSERT INTO auth.users VALUES
 ('00000000-0000-0000-0000-000000000001', NULL),
 ('00000000-0000-0000-0000-000000000002', '{"role":"guest"}'),
 ('00000000-0000-0000-0000-000000000003', '{"roles":["guest","admin"]}'),
 ('00000000-0000-0000-0000-000000000004', '{"role":"user","roles":["guest"]}'),
 ('00000000-0000-0000-0000-000000000005', '{"access_disabled":true}'),
 ('00000000-0000-0000-0000-000000000006', '{"role":"invalid","roles":["guest"]}');

\ir ../../supabase/migrations/20261017182851_optimize_statistics_and_session_summaries.sql

GRANT SELECT ON public.sessions, public.session_matches, public.profiles, public.elo_snapshots, public.match_elo_history TO service_role;

DO $$
BEGIN
    IF (SELECT array_agg(eligible ORDER BY player_id) FROM public.ranking_account_eligibility)
       IS DISTINCT FROM ARRAY[true, false, true, true, false, false] THEN
        RAISE EXCEPTION 'Eligibility backfill disagrees with app metadata precedence';
    END IF;
    UPDATE auth.users SET raw_app_meta_data = '{"role":"user"}' WHERE id = '00000000-0000-0000-0000-000000000002';
    IF NOT (SELECT eligible FROM public.ranking_account_eligibility WHERE player_id = '00000000-0000-0000-0000-000000000002') THEN
        RAISE EXCEPTION 'Eligibility projection did not update';
    END IF;
    DELETE FROM auth.users WHERE id = '00000000-0000-0000-0000-000000000006';
    IF EXISTS (SELECT 1 FROM public.ranking_account_eligibility WHERE player_id = '00000000-0000-0000-0000-000000000006') THEN
        RAISE EXCEPTION 'Deleted account retained eligibility';
    END IF;
    IF has_table_privilege('authenticated', 'public.ranking_account_eligibility', 'SELECT') OR
       has_table_privilege('authenticated', 'public.statistics_session_forms', 'SELECT') OR
       has_function_privilege('anon', 'public.get_statistics_form_baselines(uuid)', 'EXECUTE') OR
       has_function_privilege('anon', 'public.get_statistics_session_form_inputs(uuid[])', 'EXECUTE') OR
       has_function_privilege('authenticated', 'public.get_session_list_summaries(integer,integer,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'Server-only projection is exposed';
    END IF;
END;
$$;

INSERT INTO public.profiles VALUES ('00000000-0000-0000-0000-000000000001', 'Current Name', 'avatar.png');
INSERT INTO public.sessions (id, player_count, created_at, completed_at, status, best_player_id, best_player_display_name, best_player_delta) VALUES
 ('10000000-0000-0000-0000-000000000001', 4, '2026-01-01', '2026-01-01 20:00Z', 'completed', '00000000-0000-0000-0000-000000000001', 'Old Name', 12.25),
 ('10000000-0000-0000-0000-000000000002', 4, '2026-01-02', NULL, 'active', NULL, NULL, NULL),
 ('10000000-0000-0000-0000-000000000003', 4, '2026-01-03', NULL, 'active', NULL, NULL, NULL);

INSERT INTO public.session_matches (id, session_id, match_type, round_number, match_order, status, player_ids)
SELECT gen_random_uuid(), '10000000-0000-0000-0000-000000000001', 'singles', 1, n, 'completed', '[]'
FROM generate_series(1, 1005) n;
INSERT INTO public.session_matches (id, session_id, match_type, round_number, match_order, status, player_ids) VALUES
 ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000001', 'doubles', 2, 1, 'completed', '["00000000-0000-0000-0000-000000000001"]'),
 ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000002', 'singles', 1, 1, 'completed', '[]'),
 ('20000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000002', 'doubles', 2, 1, 'pending', '["00000000-0000-0000-0000-000000000001"]');
INSERT INTO public.elo_snapshots VALUES
 ('20000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 1525, 3);

DO $$
DECLARE summary record;
BEGIN
    SELECT * INTO summary FROM public.get_session_list_summaries(1, 0, 'completed');
    IF summary.singles_match_count <> 1005 OR summary.completed_singles_match_count <> 1005
       OR summary.doubles_match_count <> 1 OR summary.total_rounds <> 2 OR summary.current_round IS NOT NULL
       OR summary.best_player_display_name <> 'Current Name' OR summary.best_player_avatar <> 'avatar.png'
       OR summary.best_player_delta <> 12.25 THEN
        RAISE EXCEPTION 'Completed summary changed counts or performer data';
    END IF;
    SELECT * INTO summary FROM public.get_session_list_summaries(1, 1, NULL);
    IF summary.id <> '10000000-0000-0000-0000-000000000002' OR summary.current_round <> 2
       OR summary.completed_doubles_match_count <> 0 OR summary.doubles_match_count <> 1 THEN
        RAISE EXCEPTION 'Active summary lost pending/completed distinction or pagination';
    END IF;
    SELECT * INTO summary FROM public.get_session_list_summaries(1, 0, NULL);
    IF summary.singles_match_count <> 0 OR summary.total_rounds <> 0 OR summary.current_round <> 1 THEN
        RAISE EXCEPTION 'Empty active summary is incorrect';
    END IF;
    IF (SELECT elo FROM public.get_statistics_form_baselines('10000000-0000-0000-0000-000000000002')) <> 1525 THEN
        RAISE EXCEPTION 'Doubles baseline was lost';
    END IF;
    IF jsonb_array_length(public.get_statistics_session_form_input('10000000-0000-0000-0000-000000000001')->'matches') <> 1006 THEN
        RAISE EXCEPTION 'Form input RPC truncated a large session';
    END IF;
    UPDATE public.sessions SET statistics_revision = 0;
    UPDATE public.elo_snapshots SET elo = 1530;
    IF (SELECT statistics_revision FROM public.sessions WHERE id = '10000000-0000-0000-0000-000000000001') <> txid_current() THEN
        RAISE EXCEPTION 'Snapshot edit did not invalidate form';
    END IF;
    UPDATE public.sessions SET statistics_revision = 0;
    INSERT INTO public.match_elo_history VALUES ('20000000-0000-0000-0000-000000000001');
    IF (SELECT statistics_revision FROM public.sessions WHERE id = '10000000-0000-0000-0000-000000000001') <> txid_current() THEN
        RAISE EXCEPTION 'History insertion did not invalidate form';
    END IF;
    UPDATE public.sessions SET statistics_revision = 0;
    DELETE FROM public.match_elo_history;
    IF (SELECT statistics_revision FROM public.sessions WHERE id = '10000000-0000-0000-0000-000000000001') <> txid_current() THEN
        RAISE EXCEPTION 'History deletion did not invalidate form';
    END IF;
    UPDATE public.sessions SET statistics_revision = 0;
    UPDATE public.session_matches SET status = 'completed' WHERE id = '20000000-0000-0000-0000-000000000003';
    IF (SELECT statistics_revision FROM public.sessions WHERE id = '10000000-0000-0000-0000-000000000002') <> txid_current() THEN
        RAISE EXCEPTION 'Match update did not invalidate form';
    END IF;
END;
$$;

SET ROLE service_role;
SELECT id FROM public.get_session_list_summaries(2, 0, NULL);
SELECT session_id FROM public.get_statistics_session_form_inputs(ARRAY['10000000-0000-0000-0000-000000000001'::uuid]);
INSERT INTO public.statistics_session_forms VALUES ('10000000-0000-0000-0000-000000000001', 1, 'test', 1, '{}');
UPDATE public.statistics_session_forms SET statistics_revision = 2 WHERE session_id = '10000000-0000-0000-0000-000000000001';
RESET ROLE;

-- The newer read paths use the same compact session shape and account rules.
ALTER TABLE auth.users ADD COLUMN email text, ADD COLUMN raw_user_meta_data jsonb;
ALTER TABLE public.match_elo_history
    ADD COLUMN player1_id uuid, ADD COLUMN player2_id uuid, ADD COLUMN created_at timestamptz;
CREATE TABLE public.player_ratings (player_id uuid PRIMARY KEY, matches_played integer);
GRANT SELECT ON public.player_ratings TO service_role;

\ir ../../supabase/migrations/20261128120000_exact_session_summary.sql
\ir ../../supabase/migrations/20261128121000_audit_read_paths.sql

UPDATE auth.users SET raw_app_meta_data = '{"role":"guest"}'
WHERE id = '00000000-0000-0000-0000-000000000002';

SET ROLE service_role;
DO $$
DECLARE
    linked_id uuid := '10000000-0000-0000-0000-000000000001';
BEGIN
    IF (SELECT id FROM public.get_filtered_session_summaries(1, 0, NULL, linked_id))
       IS DISTINCT FROM linked_id THEN
        RAISE EXCEPTION 'Could not resolve the exact session';
    END IF;
    IF (SELECT count(*) FROM public.get_session_picker_players()) <> 3 OR
       EXISTS (SELECT 1 FROM public.get_session_picker_players()
               WHERE id IN ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000005')) THEN
        RAISE EXCEPTION 'Picker must exclude guest and disabled members';
    END IF;
    IF (SELECT count(*) FROM public.get_activity_identities()) <> 4 THEN
        RAISE EXCEPTION 'The activity filter must retain enabled guest identities';
    END IF;
    IF has_function_privilege('authenticated', 'public.get_session_picker_players()', 'EXECUTE') OR
       has_function_privilege('authenticated', 'public.get_activity_identities()', 'EXECUTE') OR
       has_function_privilege('anon', 'public.get_session_picker_players()', 'EXECUTE') THEN
        RAISE EXCEPTION 'Identity projection is exposed';
    END IF;
END;
$$;
RESET ROLE;
