import assert from "node:assert/strict";
import test from "node:test";
import { computeSessionForm, mergeSessionForms, type FormHistoryRecord, type FormMatchRecord } from "../../lib/statistics/session-form";

const session = { id: "session", created_at: "2026-01-01", completed_at: "2026-01-01", player_count: 4 };
function history(match: FormMatchRecord, delta = 10): FormHistoryRecord {
	return {
		match_id: match.id, player1_id: match.player_ids![0], player2_id: match.player_ids![1],
		player1_elo_before: 1500, player2_elo_before: 1500,
		player1_elo_delta: delta, player2_elo_delta: -delta,
		team1_id: null, team2_id: null, team1_elo_before: null, team2_elo_before: null,
		team1_elo_delta: null, team2_elo_delta: null,
	};
}
const match: FormMatchRecord = {
	id: "match", session_id: session.id, match_type: "singles", round_number: 1, match_order: 1,
	player_ids: ["a", "b"], team_1_id: null, team_2_id: null, team1_score: 3, team2_score: 1,
};

test("session aggregates preserve singles deltas and opportunity-adjusted form", () => {
	const result = computeSessionForm({ session, matches: [match], history: [history(match)], snapshots: [] });
	assert.deepEqual(result.singles, { deltas: { a: [10], b: [-10] }, scores: { a: [1], b: [-1] } });
});

test("merging keeps seven participations per player, including gaps in club attendance", () => {
	const forms = Array.from({ length: 20 }, (_, i) => {
		const current = { ...match, player_ids: i % 2 ? ["c", "d"] : ["a", "b"] };
		return computeSessionForm({ session, matches: [current], history: [history(current, i)], snapshots: [] });
	});
	assert.deepEqual(mergeSessionForms(forms).singles.deltas.a, [6, 8, 10, 12, 14, 16, 18]);
	assert.deepEqual(mergeSessionForms(forms).singles.deltas.c, [7, 9, 11, 13, 15, 17, 19]);
});

test("doubles aggregates seed pre-session Elo and never invent missing historical baselines", () => {
	const doubles = { ...match, match_type: "doubles" as const, player_ids: ["a", "b", "c", "d"] };
	const snapshots = doubles.player_ids.map((player_id, i) => ({ match_id: match.id, player_id, elo: i < 2 ? 1520 : 1480, matches_played: 20 }));
	const inputs = { session, matches: [doubles], history: [], snapshots };
	const known = computeSessionForm({ ...inputs, baselines: doubles.player_ids.map(player_id => ({ player_id, elo: 1500 })) });
	assert.deepEqual(known.doublesPlayers.deltas, { a: [20], b: [20], c: [-20], d: [-20] });
	assert.deepEqual(known.doublesPlayers.scores, { a: [1], b: [1], c: [-1], d: [-1] });
	assert.deepEqual(computeSessionForm(inputs).doublesPlayers.deltas, {});
	const initial = computeSessionForm({ ...inputs, snapshots: snapshots.map(row => ({ ...row, matches_played: 1 })) });
	assert.deepEqual(initial.doublesPlayers, known.doublesPlayers);
});

test("two-half sessions retain aggregate outcomes rather than classifying each half independently", () => {
	const pairs = [["a", "b"], ["c", "d"], ["a", "c"], ["b", "d"], ["a", "d"], ["b", "c"]];
	const matches = Array.from({ length: 12 }, (_, i) => ({
		...match, id: `match-${i}`, player_ids: pairs[i % 6], round_number: Math.floor(i / 2) + 1,
		match_order: i % 2 + 1, team1_score: i < 6 ? 3 : 0, team2_score: i < 6 ? 0 : 3,
	}));
	const result = computeSessionForm({ session, matches, history: matches.filter(m => m.round_number > 3).map(m => history(m)), snapshots: [] });
	assert.deepEqual(result.singles.scores, { a: [0], b: [0], c: [0], d: [0] });
});
