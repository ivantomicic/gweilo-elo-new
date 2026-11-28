import { calculateExpectedScore } from "../elo/calculation";
import { calculateOpportunityAdjustedForm, fallbackOpportunityAdjustedForm, type FormPerformanceObservation } from "../elo/form";
import { detectTwoHalfSinglesSession, getEffectiveTwoHalfSinglesScore, type TwoHalfSinglesConfig } from "../sessions/two-half-singles";

export type FormSessionRecord = {
	id: string;
	created_at: string;
	completed_at: string | null;
	player_count: number;
};

export type FormMatchRecord = {
	id: string;
	session_id: string;
	match_type: "singles" | "doubles";
	round_number: number;
	match_order: number;
	player_ids: string[] | null;
	team_1_id: string | null;
	team_2_id: string | null;
	team1_score: number | null;
	team2_score: number | null;
};

export type FormHistoryRecord = {
	match_id: string;
	player1_id: string | null;
	player2_id: string | null;
	player1_elo_before: number | string | null;
	player2_elo_before: number | string | null;
	player1_elo_delta: number | string | null;
	player2_elo_delta: number | string | null;
	team1_id: string | null;
	team2_id: string | null;
	team1_elo_before: number | string | null;
	team2_elo_before: number | string | null;
	team1_elo_delta: number | string | null;
	team2_elo_delta: number | string | null;
};

export type FormSnapshotRecord = {
	match_id: string;
	player_id: string;
	elo: number | string | null;
	matches_played: number | null;
};

export type RecentFormCategory = {
	deltas: Record<string, number[]>;
	scores: Record<string, number[]>;
};

export type RecentFormMaps = {
	singles: RecentFormCategory;
	doublesPlayers: RecentFormCategory;
	doublesTeams: RecentFormCategory;
};


function toNumber(value: unknown, fallback = 0): number {
	if (typeof value === "number") {
		return value;
	}

	if (typeof value === "string") {
		const parsed = Number(value);
		return Number.isFinite(parsed) ? parsed : fallback;
	}

	return fallback;
}

function addSessionDelta(
	target: Map<string, Map<string, number>>,
	entityId: string | null,
	sessionId: string,
	delta: unknown,
) {
	if (!entityId) return;
	const numericDelta = toNumber(delta, Number.NaN);
	if (!Number.isFinite(numericDelta)) return;

	const sessions = target.get(entityId) ?? new Map<string, number>();
	sessions.set(sessionId, (sessions.get(sessionId) ?? 0) + numericDelta);
	target.set(entityId, sessions);
}

function addSessionObservation(
	target: Map<string, Map<string, FormPerformanceObservation[]>>,
	entityId: string | null,
	sessionId: string,
	observation: FormPerformanceObservation,
) {
	if (!entityId) return;
	const sessions = target.get(entityId) ?? new Map();
	const observations = sessions.get(sessionId) ?? [];
	observations.push(observation);
	sessions.set(sessionId, observations);
	target.set(entityId, sessions);
}

function matchActualScores(match: FormMatchRecord): [number, number] | null {
	if (match.team1_score === null || match.team2_score === null) return null;
	if (match.team1_score > match.team2_score) return [1, 0];
	if (match.team1_score < match.team2_score) return [0, 1];
	return [0.5, 0.5];
}

function singlesActualScores(
	match: FormMatchRecord,
	sessionMatches: FormMatchRecord[],
	twoHalfConfig: TwoHalfSinglesConfig | null,
): [number, number] | null {
	if (!match.player_ids) return null;
	const matchesWithPlayers = sessionMatches.filter(
		(candidate): candidate is FormMatchRecord & { player_ids: string[] } =>
			candidate.player_ids !== null,
	);
	const score = getEffectiveTwoHalfSinglesScore(
		{ ...match, player_ids: match.player_ids },
		matchesWithPlayers,
		twoHalfConfig,
	);
	if (!score) return null;
	if (score.team1Score > score.team2Score) return [1, 0];
	if (score.team1Score < score.team2Score) return [0, 1];
	return [0.5, 0.5];
}

function finalizeRecentForm(
	deltas: Map<string, Map<string, number>>,
	observations: Map<string, Map<string, FormPerformanceObservation[]>>,
	sessionOrder: Map<string, number>,
): RecentFormCategory {
	const deltaResult: Record<string, number[]> = {};
	const scoreResult: Record<string, number[]> = {};

	for (const [entityId, sessions] of deltas) {
		const recent = Array.from(sessions.entries())
			.sort(
				([leftSessionId], [rightSessionId]) =>
					(sessionOrder.get(leftSessionId) ?? 0) -
					(sessionOrder.get(rightSessionId) ?? 0),
			)
			.slice(-7);

		deltaResult[entityId] = recent.map(
			([, delta]) => Math.round((delta + Number.EPSILON) * 100) / 100,
		);
		scoreResult[entityId] = recent.map(([sessionId, delta]) => {
			const sessionObservations = observations.get(entityId)?.get(sessionId) ?? [];
			const score =
				sessionObservations.length > 0
					? calculateOpportunityAdjustedForm(sessionObservations)
					: fallbackOpportunityAdjustedForm(delta);
			return Math.round((score + Number.EPSILON) * 1000) / 1000;
		});
	}

	return { deltas: deltaResult, scores: scoreResult };
}

export function computeSessionForm({ session, matches, history, snapshots, baselines = [] }: {
	session: FormSessionRecord;
	matches: FormMatchRecord[];
	history: FormHistoryRecord[];
	snapshots: FormSnapshotRecord[];
	baselines?: Array<{player_id: string; elo: number | string}>;
}): RecentFormMaps {
	const sessions = [session];
	const matchMap = new Map(matches.map((match) => [match.id, match]));
	const matchesBySession = new Map<string, FormMatchRecord[]>();
	for (const match of matches) {
		const sessionMatches = matchesBySession.get(match.session_id) ?? [];
		sessionMatches.push(match);
		matchesBySession.set(match.session_id, sessionMatches);
	}
	const twoHalfConfigBySession = new Map<
		string,
		TwoHalfSinglesConfig | null
	>();
	for (const session of sessions) {
		const sessionMatches = matchesBySession.get(session.id) ?? [];
		const matchesWithPlayers = sessionMatches.filter(
			(match): match is FormMatchRecord & { player_ids: string[] } =>
				match.player_ids !== null,
		);
		twoHalfConfigBySession.set(
			session.id,
			matchesWithPlayers.length === sessionMatches.length
				? detectTwoHalfSinglesSession(
						session.player_count,
						matchesWithPlayers,
					)
				: null,
		);
	}
	const sessionOrder = new Map(
		sessions.map((session, index) => [session.id, index]),
	);

	const singlesDeltas = new Map<string, Map<string, number>>();
	const doublesTeamDeltas = new Map<string, Map<string, number>>();
	const singlesObservations = new Map<
		string,
		Map<string, FormPerformanceObservation[]>
	>();
	const doublesTeamObservations = new Map<
		string,
		Map<string, FormPerformanceObservation[]>
	>();

	for (const historyEntry of history) {
		const match = matchMap.get(historyEntry.match_id);
		if (!match) continue;
		const actualScores =
			match.match_type === "singles"
				? singlesActualScores(
						match,
						matchesBySession.get(match.session_id) ?? [],
						twoHalfConfigBySession.get(match.session_id) ?? null,
					)
				: matchActualScores(match);

		if (match.match_type === "singles") {
			addSessionDelta(
				singlesDeltas,
				historyEntry.player1_id,
				match.session_id,
				historyEntry.player1_elo_delta,
			);
			addSessionDelta(
				singlesDeltas,
				historyEntry.player2_id,
				match.session_id,
				historyEntry.player2_elo_delta,
			);
			const player1Before = toNumber(
				historyEntry.player1_elo_before,
				Number.NaN,
			);
			const player2Before = toNumber(
				historyEntry.player2_elo_before,
				Number.NaN,
			);
			if (
				actualScores &&
				Number.isFinite(player1Before) &&
				Number.isFinite(player2Before)
			) {
				const player1Expected = calculateExpectedScore(
					player1Before,
					player2Before,
				);
				addSessionObservation(
					singlesObservations,
					historyEntry.player1_id,
					match.session_id,
					{
						actualScore: actualScores[0],
						expectedScore: player1Expected,
					},
				);
				addSessionObservation(
					singlesObservations,
					historyEntry.player2_id,
					match.session_id,
					{
						actualScore: actualScores[1],
						expectedScore: 1 - player1Expected,
					},
				);
			}
		} else {
			addSessionDelta(
				doublesTeamDeltas,
				historyEntry.team1_id,
				match.session_id,
				historyEntry.team1_elo_delta,
			);
			addSessionDelta(
				doublesTeamDeltas,
				historyEntry.team2_id,
				match.session_id,
				historyEntry.team2_elo_delta,
			);
			const team1Before = toNumber(
				historyEntry.team1_elo_before,
				Number.NaN,
			);
			const team2Before = toNumber(
				historyEntry.team2_elo_before,
				Number.NaN,
			);
			if (
				actualScores &&
				Number.isFinite(team1Before) &&
				Number.isFinite(team2Before)
			) {
				const team1Expected = calculateExpectedScore(
					team1Before,
					team2Before,
				);
				addSessionObservation(
					doublesTeamObservations,
					historyEntry.team1_id,
					match.session_id,
					{
						actualScore: actualScores[0],
						expectedScore: team1Expected,
					},
				);
				addSessionObservation(
					doublesTeamObservations,
					historyEntry.team2_id,
					match.session_id,
					{
						actualScore: actualScores[1],
						expectedScore: 1 - team1Expected,
					},
				);
			}
		}
	}

	const orderedDoublesSnapshots = snapshots
		.filter((snapshot) => matchMap.get(snapshot.match_id)?.match_type === "doubles")
		.sort((left, right) => {
			const leftMatch = matchMap.get(left.match_id)!;
			const rightMatch = matchMap.get(right.match_id)!;
			const sessionDifference =
				(sessionOrder.get(leftMatch.session_id) ?? 0) -
				(sessionOrder.get(rightMatch.session_id) ?? 0);
			if (sessionDifference !== 0) return sessionDifference;
			if (leftMatch.round_number !== rightMatch.round_number) {
				return leftMatch.round_number - rightMatch.round_number;
			}
			return leftMatch.match_order - rightMatch.match_order;
		});

	const doublesPlayerDeltas = new Map<string, Map<string, number>>();
	const doublesPlayerObservations = new Map<
		string,
		Map<string, FormPerformanceObservation[]>
	>();
	const previousPlayerElo = new Map<string, number>(baselines.map(row => [row.player_id, Number(row.elo)]));
	const unknownBaselineSession = new Map<string, string>();
	const unscorablePlayerSessions = new Set<string>();
	const playerBeforeByMatch = new Map<string, Map<string, number>>();

	for (const snapshot of orderedDoublesSnapshots) {
		const match = matchMap.get(snapshot.match_id);
		if (!match) continue;

		const eloAfter = toNumber(snapshot.elo, Number.NaN);
		if (!Number.isFinite(eloAfter)) continue;

		const previousElo = previousPlayerElo.get(snapshot.player_id);
		const canUseInitialBaseline =
			previousElo === undefined && (snapshot.matches_played ?? 0) <= 1;
		if (previousElo === undefined && !canUseInitialBaseline) {
			unknownBaselineSession.set(snapshot.player_id, match.session_id);
			unscorablePlayerSessions.add(
				`${snapshot.player_id}:${match.session_id}`,
			);
		}

		const baselineUnknownForThisSession =
			unknownBaselineSession.get(snapshot.player_id) === match.session_id;
		if (
			(previousElo !== undefined || canUseInitialBaseline) &&
			!baselineUnknownForThisSession
		) {
			const players = playerBeforeByMatch.get(snapshot.match_id) ?? new Map();
			players.set(snapshot.player_id, previousElo ?? 1500);
			playerBeforeByMatch.set(snapshot.match_id, players);
			addSessionDelta(
				doublesPlayerDeltas,
				snapshot.player_id,
				match.session_id,
				eloAfter - (previousElo ?? 1500),
			);
		}
		previousPlayerElo.set(snapshot.player_id, eloAfter);
		if (
			unknownBaselineSession.has(snapshot.player_id) &&
			unknownBaselineSession.get(snapshot.player_id) !== match.session_id
		) {
			unknownBaselineSession.delete(snapshot.player_id);
		}
	}

	for (const match of matches) {
		if (match.match_type !== "doubles") continue;
		const playerIds = match.player_ids ?? [];
		const beforeRatings = playerBeforeByMatch.get(match.id);
		const actualScores = matchActualScores(match);
		if (playerIds.length !== 4 || !beforeRatings || !actualScores) continue;
		const ratings = playerIds.map((playerId) => beforeRatings.get(playerId));
		if (ratings.some((rating) => rating === undefined)) continue;

		const team1Average = (ratings[0]! + ratings[1]!) / 2;
		const team2Average = (ratings[2]! + ratings[3]!) / 2;
		const team1Expected = calculateExpectedScore(
			team1Average,
			team2Average,
		);
		playerIds.forEach((playerId, index) => {
			if (
				unscorablePlayerSessions.has(`${playerId}:${match.session_id}`)
			) {
				return;
			}
			const isTeam1 = index < 2;
			addSessionObservation(
				doublesPlayerObservations,
				playerId,
				match.session_id,
				{
					actualScore: actualScores[isTeam1 ? 0 : 1],
					expectedScore: isTeam1
						? team1Expected
						: 1 - team1Expected,
				},
			);
		});
	}

	return {
		singles: finalizeRecentForm(
			singlesDeltas,
			singlesObservations,
			sessionOrder,
		),
		doublesPlayers: finalizeRecentForm(
			doublesPlayerDeltas,
			doublesPlayerObservations,
			sessionOrder,
		),
		doublesTeams: finalizeRecentForm(
			doublesTeamDeltas,
			doublesTeamObservations,
			sessionOrder,
		),
	};
}

export function mergeSessionForms(forms: RecentFormMaps[]): RecentFormMaps {
	const result: RecentFormMaps = {
		singles: { deltas: {}, scores: {} },
		doublesPlayers: { deltas: {}, scores: {} },
		doublesTeams: { deltas: {}, scores: {} },
	};
	for (const form of forms) {
		for (const category of ["singles", "doublesPlayers", "doublesTeams"] as const) {
			for (const [id, deltas] of Object.entries(form[category].deltas)) {
				result[category].deltas[id] = [...(result[category].deltas[id] ?? []), ...deltas].slice(-7);
				result[category].scores[id] = [...(result[category].scores[id] ?? []), ...form[category].scores[id]].slice(-7);
			}
		}
	}
	return result;
}
