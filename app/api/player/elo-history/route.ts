import { NextRequest, NextResponse } from "next/server";
import { createClient } from "@supabase/supabase-js";
import { getAuthToken } from "../../_utils/auth";
import {
	detectTwoHalfSinglesSession,
	getEffectiveTwoHalfSinglesScore,
	type TwoHalfSinglesMatch,
	type TwoHalfSinglesConfig,
} from "@/lib/sessions/two-half-singles";
import { fetchAllQueryPages, fetchQueryByIds } from "@/lib/supabase/pagination";
import { recentSessionHistory } from "@/lib/elo/recent-history";
import { buildEloHistoryMatchPerspective } from "@/lib/elo/history";

type HistorySession = { id: string; created_at: string; player_count: number };
type HistoryMatch = TwoHalfSinglesMatch & { session_id: string; sessions: HistorySession | null };
type HistoryRecord = {
	match_id: string; player1_id: string | null; player2_id: string | null;
	player1_elo_after: number | string | null; player2_elo_after: number | string | null;
	player1_elo_delta: number | string | null; player2_elo_delta: number | string | null;
	created_at: string; session_matches: HistoryMatch;
};

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
const supabaseAnonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;

if (!supabaseUrl || !supabaseAnonKey) {
	throw new Error("Missing Supabase environment variables");
}

/**
 * GET /api/player/elo-history
 *
 * Fetch Elo history for a player
 *
 * Query parameters:
 * - playerId (optional): Player ID to fetch history for. If not provided, uses the authenticated user's ID.
 *
 * Security:
 * - Requires authentication
 * - If playerId is provided, returns that player's Elo history
 * - If playerId is not provided, returns the current user's Elo history
 */
export async function GET(request: NextRequest) {
	try {
		// Get JWT token from Authorization header or X-Supabase-Token
		const token = getAuthToken(request);
		if (!token) {
			return NextResponse.json(
				{ error: "Unauthorized. Authentication required." },
				{ status: 401 }
			);
		}

		// Create Supabase client with user's JWT token (so RLS works correctly)
		const supabase = createClient(supabaseUrl!, supabaseAnonKey!, {
			global: {
				headers: {
					Authorization: `Bearer ${token}`,
				},
			},
		});

		// Verify user is authenticated
		const {
			data: { user },
			error: userError,
		} = await supabase.auth.getUser(token);

		if (userError || !user) {
			return NextResponse.json(
				{ error: "Unauthorized. Authentication required." },
				{ status: 401 }
			);
		}

		// Get optional playerId from query parameters
		const { searchParams } = new URL(request.url);
		const requestedPlayerId = searchParams.get("playerId")?.toLowerCase();

		// Use requested playerId if provided, otherwise use authenticated user's ID
		const userId = requestedPlayerId || user.id.toLowerCase();

		// Embed ordering and session metadata in the first read. The independent
		// current rating request runs alongside it; no unbounded IN URL is built.
		const historyQuery = () => supabase.from("match_elo_history")
			.select("match_id, player1_id, player2_id, player1_elo_after, player2_elo_after, player1_elo_delta, player2_elo_delta, created_at, session_matches!inner(id, session_id, round_number, match_order, match_type, player_ids, team1_score, team2_score, sessions(id, created_at, player_count))")
			.eq("session_matches.match_type", "singles");
		const view = searchParams.get("view");
		const homeTrend = view === "home" || view === "home-widget";
		const widgetElo: { elo: number; delta: number | null }[] = [];
		const historyRequest = homeTrend
			? recentSessionHistory<HistoryRecord>(async (side, offset, size) => {
				const rating = side === "player1_id" ? "player1_elo_after" : "player2_elo_after";
				const { data, error } = await historyQuery().eq(side, userId).not(rating, "is", null)
					.order("created_at", { ascending: false }).order("match_id", { ascending: false })
					.range(offset, offset + size - 1).returns<HistoryRecord[]>();
				if (error) throw error;
				return data ?? [];
			}, view === "home-widget" ? row => {
				const first = row.player1_id === userId;
				const elo = first ? row.player1_elo_after : row.player2_elo_after;
				const delta = first ? row.player1_elo_delta : row.player2_elo_delta;
				if (elo != null) widgetElo.push({
					elo: Math.round(Number(elo)), delta: delta == null ? null : Math.round(Number(delta)),
				});
			} : undefined)
			: fetchAllQueryPages<HistoryRecord>((from, to) => historyQuery()
				.or(`player1_id.eq.${userId},player2_id.eq.${userId}`)
				.order("created_at").order("match_id").range(from, to).returns<HistoryRecord[]>());
		const [eloHistory, ratingResult] = await Promise.all([
			historyRequest,
			supabase.from("player_ratings").select("elo").eq("player_id", userId).maybeSingle(),
		]);
		if (ratingResult.error) throw ratingResult.error;
		const currentRating = ratingResult.data;
		const matches = eloHistory.map(entry => entry.session_matches);
		const matchMap = new Map(matches.map(match => [match.id, match]));
		const sessions = [...new Map(matches.flatMap(match => match.sessions ? [[match.session_id, match.sessions] as const] : [])).values()];
		const sessionIds = sessions.map(session => session.id);
		const playerIds = [...new Set(eloHistory.flatMap(entry => [entry.player1_id, entry.player2_id])
			.filter((id): id is string => Boolean(id)))];
		const [profiles, allSessionMatches] = await Promise.all([
			fetchQueryByIds<{ id: string; display_name: string | null }>(playerIds, (ids, from, to) =>
				supabase.from("profiles").select("id, display_name").in("id", ids).order("id").range(from, to)),
			fetchQueryByIds<TwoHalfSinglesMatch & { session_id: string }>(sessionIds, (ids, from, to) =>
				supabase.from("session_matches")
					.select("id, session_id, round_number, match_order, match_type, player_ids, team1_score, team2_score")
					.in("session_id", ids).order("id").range(from, to)),
		]);
		const usersMap = new Map(profiles.map(profile => [profile.id, profile.display_name || "User"]));
		const sessionDateMap = new Map(sessions.map(session => [session.id, session.created_at]));
		const matchesBySession = new Map<string, Array<TwoHalfSinglesMatch & { session_id: string }>>();
		for (const match of allSessionMatches) {
			const sessionMatches = matchesBySession.get(match.session_id) ?? [];
			sessionMatches.push(match);
			matchesBySession.set(match.session_id, sessionMatches);
		}
		const configBySession = new Map<string, TwoHalfSinglesConfig | null>(sessions.map(session => [
			session.id, detectTwoHalfSinglesSession(session.player_count, matchesBySession.get(session.id) ?? []),
		]));

		// Build data points for the chart - only include singles matches
		const dataPoints: Array<{
			match: number;
			elo: number;
			date: string;
			sessionId: string | null;
			opponent: string;
			opponentId: string | null;
			delta: number;
			scoreFor: number | null;
			scoreAgainst: number | null;
			result: "win" | "loss" | "draw" | null;
		}> = [];

		if (eloHistory && eloHistory.length > 0) {
			// Filter to only singles matches and sort by match order
			const singlesEntries = eloHistory
				.filter((entry) => {
					const match = matchMap.get(entry.match_id);
					return match?.match_type === "singles";
				})
				.sort((a, b) => {
					const matchA = matchMap.get(a.match_id);
					const matchB = matchMap.get(b.match_id);
					if (!matchA || !matchB) return 0;
					if (matchA.session_id !== matchB.session_id) {
						// Different sessions - sort by created_at
						return new Date(a.created_at).getTime() - new Date(b.created_at).getTime();
					}
					if (matchA.round_number !== matchB.round_number) {
						return matchA.round_number - matchB.round_number;
					}
					return matchA.match_order - matchB.match_order;
				});

			let matchIndex = 0;
			for (const entry of singlesEntries) {
				const isPlayer1 = entry.player1_id === userId;
				const eloAfter = isPlayer1
					? entry.player1_elo_after
					: entry.player2_elo_after;
				const eloDelta = isPlayer1
					? entry.player1_elo_delta
					: entry.player2_elo_delta;

				if (eloAfter !== null && eloAfter !== undefined) {
					const eloNum =
						typeof eloAfter === "string"
							? parseFloat(eloAfter)
							: Number(eloAfter);

					const deltaNum =
						eloDelta !== null && eloDelta !== undefined
							? typeof eloDelta === "string"
								? parseFloat(eloDelta)
								: Number(eloDelta)
							: 0;

					const match = matchMap.get(entry.match_id);
					const sessionDate = match?.session_id
						? sessionDateMap.get(match.session_id) || entry.created_at
						: entry.created_at;

					// Get opponent name
					const opponentId = isPlayer1 ? entry.player2_id : entry.player1_id;
					const opponentName = opponentId ? usersMap.get(opponentId) || "Unknown" : "Unknown";
					const sessionMatches = match?.session_id
						? matchesBySession.get(match.session_id) || []
						: [];
					const aggregateConfig = match?.session_id ? configBySession.get(match.session_id) ?? null : null;
					const effectiveScore = match
						? getEffectiveTwoHalfSinglesScore<TwoHalfSinglesMatch>(
								match as TwoHalfSinglesMatch,
								sessionMatches,
								aggregateConfig,
							)
						: null;
					const matchResult = buildEloHistoryMatchPerspective(
						isPlayer1,
						effectiveScore?.team1Score ?? match?.team1_score,
						effectiveScore?.team2Score ?? match?.team2_score,
					);

					dataPoints.push({
						match: matchIndex + 1,
						elo: eloNum,
						date: sessionDate,
						sessionId: match?.session_id ?? null,
						opponent: opponentName,
						opponentId,
						delta: deltaNum,
						...matchResult,
					});
					matchIndex++;
				}
			}
		}

		// If no matches, use current rating or default to 1500
		if (dataPoints.length === 0) {
			const currentElo =
				currentRating?.elo !== null && currentRating?.elo !== undefined
					? typeof currentRating.elo === "string"
						? parseFloat(currentRating.elo)
						: Number(currentRating.elo)
					: 1500;

			return NextResponse.json({
				data: [{ match: 0, elo: currentElo, date: new Date().toISOString() }],
				currentElo: currentElo,
			});
		}

		// Get current Elo (last point or from ratings table)
		const currentElo =
			dataPoints.length > 0
				? dataPoints[dataPoints.length - 1].elo
				: currentRating?.elo !== null && currentRating?.elo !== undefined
				? typeof currentRating.elo === "string"
					? parseFloat(currentRating.elo)
					: Number(currentRating.elo)
				: 1500;

		return NextResponse.json({
			data: dataPoints,
			...(view === "home-widget" && { widgetElo: widgetElo.reverse() }),
			currentElo: currentElo,
		});
	} catch (error) {
		console.error("Unexpected error in GET /api/player/elo-history:", error);
		return NextResponse.json(
			{ error: "Internal server error" },
			{ status: 500 }
		);
	}
}
