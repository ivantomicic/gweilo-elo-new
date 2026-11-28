import assert from "node:assert/strict";
import test from "node:test";
import { calculateRankStartTimes, dedupeAndSortSessions, rankDurationDays } from "../../lib/elo/rank-duration-calculation";

test("rank starts stop at a rank change and respect the minimum match count", () => {
	const sessions = [3, 2, 1].map(n => ({ id: String(n), completed_at: `2026-01-0${n}T00:00:00Z` }));
	const starts = new Map(calculateRankStartTimes({
		currentEntities: [{ entityId: "a", elo: 1600 }, { entityId: "b", elo: 1500 }],
		sessions,
		snapshotRows: [
			{ session_id: "3", entity_id: "a", elo: 1600, matches_played: 20 },
			{ session_id: "3", entity_id: "b", elo: 1500, matches_played: 20 },
			{ session_id: "2", entity_id: "a", elo: 1550, matches_played: 15 },
			{ session_id: "2", entity_id: "b", elo: 1500, matches_played: 15 },
			{ session_id: "1", entity_id: "a", elo: 1500, matches_played: 10 },
			{ session_id: "1", entity_id: "b", elo: 1600, matches_played: 10 },
		], minMatches: 12,
	}));
	assert.equal(starts.get("a"), Date.parse("2026-01-02T00:00:00Z"));
	assert.equal(starts.get("b"), Date.parse("2026-01-02T00:00:00Z"));
});

test("cached rank timestamps age correctly without recomputing historical rankings", () => {
	const start = Date.parse("2026-01-01T00:00:00Z");
	assert.equal(rankDurationDays(start, start - 1), 1);
	assert.equal(rankDurationDays(start, start + 86_400_000 - 1), 1);
	assert.equal(rankDurationDays(start, start + 2 * 86_400_000), 2);
});

test("incomplete session dates do not enter cached rank history", () => {
	assert.deepEqual(dedupeAndSortSessions([
		{ id: "invalid", completed_at: "bad" }, { id: "none", completed_at: null },
		{ id: "one", completed_at: "2026-01-01" }, { id: "one", completed_at: "2026-01-01" },
	]), [{ id: "one", completed_at: "2026-01-01" }]);
});
