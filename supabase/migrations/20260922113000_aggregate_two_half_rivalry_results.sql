-- Singles-only schedules for four, five, and six players are played in two
-- halves. Only the second-half fixture is the final rated result; its score is
-- the sum of both halves. Rivalry stats previously counted each half as a
-- separate match, which could add a win, loss, or draw that never occurred.
CREATE OR REPLACE FUNCTION public.get_rivalry_pair_stats(
	recent_session_limit INTEGER DEFAULT 4
)
RETURNS TABLE (
	player_a_id UUID,
	player_b_id UUID,
	total_matches BIGINT,
	player_a_wins BIGINT,
	player_b_wins BIGINT,
	draws BIGINT,
	last_played_at TIMESTAMPTZ,
	latest_winner_id UUID,
	current_streak BIGINT,
	close_loss_in_current_streak BOOLEAN,
	recent_shared_session_count BIGINT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $rivalry_stats$
	WITH recent_sessions AS MATERIALIZED (
		SELECT s.id
		FROM public.sessions s
		WHERE s.status = 'completed' AND s.completed_at IS NOT NULL
		ORDER BY s.completed_at DESC NULLS LAST, s.created_at DESC, s.id DESC
		LIMIT GREATEST(recent_session_limit, 0)
	),
	format_candidates AS MATERIALIZED (
		SELECT
			s.id AS session_id,
			CASE s.player_count WHEN 4 THEN 3 ELSE 5 END AS half_round_count,
			CASE s.player_count WHEN 6 THEN 3 ELSE 2 END AS matches_per_round
		FROM public.sessions s
		WHERE s.player_count IN (4, 5, 6)
	),
	two_half_sessions AS MATERIALIZED (
		SELECT fc.*
		FROM format_candidates fc
		WHERE NOT EXISTS (
			SELECT 1
			FROM generate_series(1, fc.half_round_count * 2) AS expected(round_number)
			WHERE (
				SELECT COUNT(*)
				FROM public.session_matches round_match
				WHERE round_match.session_id = fc.session_id
					AND round_match.round_number = expected.round_number
			) <> fc.matches_per_round
		)
		AND NOT EXISTS (
			SELECT 1
			FROM public.session_matches invalid_match
			WHERE invalid_match.session_id = fc.session_id
				AND (
					invalid_match.round_number IS NULL
					OR invalid_match.round_number < 1
					OR invalid_match.round_number > fc.half_round_count * 2
					OR invalid_match.match_type <> 'singles'
					OR CASE
						WHEN jsonb_typeof(invalid_match.player_ids) = 'array'
							THEN jsonb_array_length(invalid_match.player_ids) <> 2
						ELSE TRUE
					END
				)
		)
		AND NOT EXISTS (
			SELECT 1
			FROM public.session_matches first_half
			WHERE first_half.session_id = fc.session_id
				AND first_half.round_number BETWEEN 1 AND fc.half_round_count
				AND NOT EXISTS (
					SELECT 1
					FROM public.session_matches second_half
					WHERE second_half.session_id = first_half.session_id
						AND second_half.round_number =
							first_half.round_number + fc.half_round_count
						AND second_half.match_order = first_half.match_order
						AND LEAST(
								first_half.player_ids ->> 0,
								first_half.player_ids ->> 1
							) = LEAST(
								second_half.player_ids ->> 0,
								second_half.player_ids ->> 1
							)
						AND GREATEST(
								first_half.player_ids ->> 0,
								first_half.player_ids ->> 1
							) = GREATEST(
								second_half.player_ids ->> 0,
								second_half.player_ids ->> 1
							)
				)
		)
	),
	scored_matches AS (
		SELECT
			sm.id AS match_id,
			sm.session_id,
			COALESCE(NULLIF(sm.player_ids ->> 0, '')::UUID, meh.player1_id) AS player1_id,
			COALESCE(NULLIF(sm.player_ids ->> 1, '')::UUID, meh.player2_id) AS player2_id,
			CASE
				WHEN two_half.session_id IS NULL THEN COALESCE(sm.team1_score, 0)
				WHEN first_half.player_ids ->> 0 = sm.player_ids ->> 0
					THEN COALESCE(first_half.team1_score, 0) + COALESCE(sm.team1_score, 0)
				ELSE COALESCE(first_half.team2_score, 0) + COALESCE(sm.team1_score, 0)
			END AS effective_team1_score,
			CASE
				WHEN two_half.session_id IS NULL THEN COALESCE(sm.team2_score, 0)
				WHEN first_half.player_ids ->> 1 = sm.player_ids ->> 1
					THEN COALESCE(first_half.team2_score, 0) + COALESCE(sm.team2_score, 0)
				ELSE COALESCE(first_half.team1_score, 0) + COALESCE(sm.team2_score, 0)
			END AS effective_team2_score,
			COALESCE(s.completed_at, s.created_at, sm.created_at) AS played_at,
			COALESCE(sm.round_number, 0) AS round_number,
			COALESCE(sm.match_order, 0) AS match_order,
			sm.created_at AS match_created_at,
			(rs.id IS NOT NULL) AS is_recent_session
		FROM public.session_matches sm
		JOIN public.sessions s ON s.id = sm.session_id
		LEFT JOIN two_half_sessions two_half ON two_half.session_id = sm.session_id
		LEFT JOIN public.session_matches first_half
			ON two_half.session_id IS NOT NULL
			AND first_half.session_id = sm.session_id
			AND first_half.round_number = sm.round_number - two_half.half_round_count
			AND first_half.match_order = sm.match_order
		LEFT JOIN LATERAL (
			SELECT history.player1_id, history.player2_id
			FROM public.match_elo_history history
			WHERE history.match_id = sm.id
			ORDER BY history.created_at DESC, history.id DESC
			LIMIT 1
		) meh ON TRUE
		LEFT JOIN recent_sessions rs ON rs.id = sm.session_id
		WHERE sm.status = 'completed'
			AND sm.match_type = 'singles'
			AND sm.is_rated = true
			AND (
				two_half.session_id IS NULL
				OR sm.round_number > two_half.half_round_count
			)
	),
	raw_matches AS (
		SELECT
			scored.*,
			CASE
				WHEN scored.effective_team1_score = scored.effective_team2_score THEN NULL
				WHEN scored.effective_team1_score > scored.effective_team2_score
					THEN scored.player1_id
				ELSE scored.player2_id
			END AS winner_id,
			ABS(scored.effective_team1_score - scored.effective_team2_score) AS set_margin
		FROM scored_matches scored
	),
	normalized_matches AS (
		SELECT
			rm.*,
			LEAST(rm.player1_id, rm.player2_id) AS player_a_id,
			GREATEST(rm.player1_id, rm.player2_id) AS player_b_id
		FROM raw_matches rm
		WHERE rm.player1_id IS NOT NULL
			AND rm.player2_id IS NOT NULL
			AND rm.player1_id <> rm.player2_id
	),
	ordered_matches AS (
		SELECT
			nm.*,
			FIRST_VALUE(nm.winner_id) OVER (
				PARTITION BY nm.player_a_id, nm.player_b_id
				ORDER BY nm.played_at DESC, nm.round_number DESC,
					nm.match_order DESC, nm.match_created_at DESC, nm.match_id DESC
			) AS latest_winner_id
		FROM normalized_matches nm
	),
	streak_marked AS (
		SELECT
			om.*,
			COUNT(*) FILTER (WHERE om.winner_id IS DISTINCT FROM om.latest_winner_id)
				OVER (
					PARTITION BY om.player_a_id, om.player_b_id
					ORDER BY om.played_at DESC, om.round_number DESC,
						om.match_order DESC, om.match_created_at DESC, om.match_id DESC
					ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
				) AS streak_breaks
		FROM ordered_matches om
	)
	SELECT
		sm.player_a_id,
		sm.player_b_id,
		COUNT(*) AS total_matches,
		COUNT(*) FILTER (WHERE sm.winner_id = sm.player_a_id) AS player_a_wins,
		COUNT(*) FILTER (WHERE sm.winner_id = sm.player_b_id) AS player_b_wins,
		COUNT(*) FILTER (WHERE sm.winner_id IS NULL) AS draws,
		MAX(sm.played_at) AS last_played_at,
		sm.latest_winner_id,
		COUNT(*) FILTER (
			WHERE sm.latest_winner_id IS NOT NULL AND sm.streak_breaks = 0
		) AS current_streak,
		COALESCE(
			BOOL_OR(sm.set_margin <= 1) FILTER (
				WHERE sm.latest_winner_id IS NOT NULL AND sm.streak_breaks = 0
			),
			FALSE
		) AS close_loss_in_current_streak,
		COUNT(DISTINCT sm.session_id) FILTER (WHERE sm.is_recent_session)
			AS recent_shared_session_count
	FROM streak_marked sm
	GROUP BY sm.player_a_id, sm.player_b_id, sm.latest_winner_id;
$rivalry_stats$;

REVOKE ALL ON FUNCTION public.get_rivalry_pair_stats(INTEGER)
	FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_rivalry_pair_stats(INTEGER) TO service_role;

-- Snapshots contain the old pair totals. The next mission read regenerates all
-- of them with the corrected function.
DELETE FROM public.rivalry_mission_snapshots;

NOTIFY pgrst, 'reload schema';
