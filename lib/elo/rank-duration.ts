import { unstable_cache } from "next/cache";
import { createAdminClient } from "@/lib/supabase/admin";
import { calculateRankStartTimes, rankDurationDays, sortRankedEntities, dedupeAndSortSessions,
	type RankDurationEntityState, type RankDurationEntityType, type RankDurationResult,
	type CompletedSessionRecord, type SessionSnapshotRecord } from "./rank-duration-calculation";
export type { RankDurationEntityType, RankDurationEntityState, RankDurationResult } from "./rank-duration-calculation";

const PAGE_SIZE = 1000;

async function getRankDurationSessions(
	adminClient = createAdminClient()
): Promise<CompletedSessionRecord[]> {
	const sessions: CompletedSessionRecord[] = [];
	let from = 0;

	while (true) {
		const { data, error } = await adminClient
			.from("sessions")
			.select("id, completed_at")
			.eq("status", "completed")
			.order("completed_at", { ascending: false }).order("id", { ascending: false })
			.range(from, from + PAGE_SIZE - 1);

		if (error) {
			console.error(
				"[RANK_DURATION] Failed to fetch completed sessions:",
				error
			);
			throw error;
		}

		const page = (data || []) as CompletedSessionRecord[];
		sessions.push(...page);

		if (page.length < PAGE_SIZE) {
			break;
		}

		from += PAGE_SIZE;
	}

	return dedupeAndSortSessions(sessions);
}

async function getRankDurationSnapshotRows({
	adminClient = createAdminClient(),
	entityType,
	entityIds = null,
}: {
	adminClient?: ReturnType<typeof createAdminClient>;
	entityType: RankDurationEntityType;
	entityIds?: Set<string> | null;
}): Promise<SessionSnapshotRecord[]> {
	const snapshotRows: SessionSnapshotRecord[] = [];
	const entityIdList = entityIds ? Array.from(entityIds) : null;

	if (entityIdList && entityIdList.length === 0) {
		return snapshotRows;
	}

	let from = 0;
	while (true) {
		let query = adminClient
			.from("session_rating_snapshots")
			.select("session_id, entity_id, elo, matches_played")
			.eq("entity_type", entityType);

		if (entityIdList) {
			query = query.in("entity_id", entityIdList);
		}

		const { data, error } = await query.order("session_id").order("entity_id").range(from, from + PAGE_SIZE - 1);

		if (error) {
			console.error(
				"[RANK_DURATION] Failed to fetch session snapshots:",
				error
			);
			throw error;
		}

		const page = (data || []) as SessionSnapshotRecord[];
		snapshotRows.push(...page);

		if (page.length < PAGE_SIZE) {
			break;
		}

		from += PAGE_SIZE;
	}

	return snapshotRows;
}

const getCachedRankStartTimes = unstable_cache(
	async (currentEntities: RankDurationEntityState[], entityType: RankDurationEntityType, minMatches: number | null, _latestSessionId: string | null): Promise<Array<[string, number]>> => {
		const adminClient = createAdminClient();
		const [sessions, snapshotRows] = await Promise.all([
			getRankDurationSessions(adminClient),
			getRankDurationSnapshotRows({ adminClient, entityType, entityIds: new Set(currentEntities.map(entity => entity.entityId)) }),
		]);
		return calculateRankStartTimes({ currentEntities, sessions, snapshotRows, minMatches });
	},
	["statistics-rank-start-times-v1"],
	{ revalidate: 60, tags: ["statistics"] },
);

export async function computeCurrentRankDurations({
	currentEntities, entityType, minMatches = null, now = new Date(), latestSessionId = null,
}: {
	currentEntities: RankDurationEntityState[];
	entityType: RankDurationEntityType;
	minMatches?: number | null;
	now?: Date;
	latestSessionId?: string | null;
}): Promise<Map<string, RankDurationResult>> {
	if (currentEntities.length === 0) return new Map();
	const starts = await getCachedRankStartTimes(
		sortRankedEntities(currentEntities), entityType, minMatches, latestSessionId,
	);
	return new Map(starts.map(([id, startedAt]) => [id, {
		days: rankDurationDays(startedAt, now.getTime()),
	}]));
}
