export type RankDurationEntityType =
	| "player_singles"
	| "player_doubles"
	| "double_team";

export type RankDurationEntityState = {
	entityId: string;
	elo: number;
};

export type RankDurationResult = {
	days: number;
};

export type CompletedSessionRecord = {
	id: string;
	completed_at: string | null;
};

export type SessionSnapshotRecord = {
	session_id: string;
	entity_id: string;
	elo: number | string | null;
	matches_played: number | null;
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

export function sortRankedEntities<T extends { entityId: string; elo: number }>(
	entities: T[]
) {
	return [...entities].sort((a, b) => {
		if (b.elo !== a.elo) {
			return b.elo - a.elo;
		}

		return a.entityId.localeCompare(b.entityId);
	});
}

function buildRankingMap(
	entities: Array<{ entityId: string; elo: number }>
): Map<string, number> {
	const rankingMap = new Map<string, number>();

	sortRankedEntities(entities).forEach((entity, index) => {
		rankingMap.set(entity.entityId, index + 1);
	});

	return rankingMap;
}

function getCompletedAtMs(session: CompletedSessionRecord): number | null {
	if (!session.completed_at) {
		return null;
	}

	const completedAtMs = new Date(session.completed_at).getTime();
	return Number.isFinite(completedAtMs) ? completedAtMs : null;
}

export function dedupeAndSortSessions(
	sessions: CompletedSessionRecord[]
): CompletedSessionRecord[] {
	const sessionMap = new Map<string, CompletedSessionRecord>();

	for (const session of sessions) {
		if (getCompletedAtMs(session) !== null) {
			sessionMap.set(session.id, session);
		}
	}

	return Array.from(sessionMap.values()).sort((a, b) => {
		return (getCompletedAtMs(b) ?? 0) - (getCompletedAtMs(a) ?? 0);
	});
}

function buildSessionRankings({
	sessions,
	snapshotRows,
	currentEntityIds,
	minMatches,
}: {
	sessions: CompletedSessionRecord[];
	snapshotRows: SessionSnapshotRecord[];
	currentEntityIds: Set<string> | null;
	minMatches: number | null;
}): Map<string, Map<string, number>> {
	const rowsBySession = new Map<string, SessionSnapshotRecord[]>();

	for (const row of snapshotRows) {
		const existingRows = rowsBySession.get(row.session_id) || [];
		existingRows.push(row);
		rowsBySession.set(row.session_id, existingRows);
	}

	const rankingsBySession = new Map<string, Map<string, number>>();

	for (const session of sessions) {
		const rankedEntities = (rowsBySession.get(session.id) || [])
			.filter((row) => {
				if (currentEntityIds && !currentEntityIds.has(row.entity_id)) {
					return false;
				}

				if (minMatches === null) {
					return true;
				}

				return toNumber(row.matches_played) >= minMatches;
			})
			.map((row) => ({
				entityId: row.entity_id,
				elo: toNumber(row.elo, 1500),
			}));

		rankingsBySession.set(session.id, buildRankingMap(rankedEntities));
	}

	return rankingsBySession;
}

export function calculateRankStartTimes({ currentEntities, sessions, snapshotRows, minMatches = null }: {
	currentEntities: RankDurationEntityState[];
	sessions: CompletedSessionRecord[];
	snapshotRows: SessionSnapshotRecord[];
	minMatches?: number | null;
}): Array<[string, number]> {
	const starts: Array<[string, number]> = [];
	const currentRanking = buildRankingMap(currentEntities);
	const currentEntityIds = new Set(currentEntities.map((entity) => entity.entityId));

	const rankingsBySession = buildSessionRankings({
		sessions,
		snapshotRows,
		currentEntityIds,
		minMatches,
	});

	for (const entity of currentEntities) {
		const currentRank = currentRanking.get(entity.entityId);
		if (!currentRank) {
			continue;
		}

		let startMs: number | null = null;
		let matchedLatestRank = false;
		let foundDifferentRank = false;

		for (const session of sessions) {
			if (foundDifferentRank) {
				break;
			}

			const completedAtMs = getCompletedAtMs(session);
			if (completedAtMs === null) {
				continue;
			}

			const historicalRank = rankingsBySession
				.get(session.id)
				?.get(entity.entityId);

			if (historicalRank === currentRank) {
				matchedLatestRank = true;
				startMs = completedAtMs;
			} else {
				foundDifferentRank = true;
			}
		}

		if (!matchedLatestRank || startMs === null) {
			continue;
		}

		starts.push([entity.entityId, startMs]);
	}

	return starts;
}

export function rankDurationDays(startedAt: number, now: number) {
	return Math.max(1, Math.floor(Math.max(0, now - startedAt) / (24 * 60 * 60 * 1000)));
}
