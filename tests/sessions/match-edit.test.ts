import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { getMatchEditParts, matchEditStoredScore, matchEditTotal, parseMatchEditScore } from "../../lib/sessions/match-edit";
import { detectTwoHalfSinglesSession } from "../../lib/sessions/two-half-singles";
import { generateSchedule } from "../../lib/sessions/schedule";

const fixture = (count: 4 | 5 | 6 = 4) => {
	const players = Array.from({ length: count }, (_, i) => ({ id: String(i), name: String(i), avatar: null }));
	const matches = generateSchedule(players, { fourPlayerFormat: "singles", sixPlayerFormat: "singles" }).flatMap((round) =>
		round.matches.map((match, order) => ({
			id: `${round.roundNumber}-${order}`, round_number: round.roundNumber, match_order: order,
			match_type: match.type, player_ids: match.players.map((player) => player.id), status: "completed",
			team1_score: 3 as number | null, team2_score: 1 as number | null,
		})),
	);
	const config = detectTwoHalfSinglesSession(count, matches)!;
	const first = matches[0];
	const second = matches.find((match) => match.round_number === config.halfRoundCount + 1 && match.match_order === first.match_order)!;
	second.player_ids = [...first.player_ids].reverse();
	second.team1_score = 2;
	second.team2_score = 3;
	return { matches, config, first, second };
};

describe("match editing", () => {
	for (const count of [4, 5, 6] as const) {
		it(`offers both halves for a closed ${count}-player session using stored scores`, () => {
			const { matches, config, first, second } = fixture(count);
			const parts = getMatchEditParts({ ...second, team1_score: 3, team2_score: 6 }, matches, config);
			assert.deepEqual(parts.map((part) => [part.id, part.half, part.team1Score, part.team2Score]), [
				[first.id, 1, 1, 3], [second.id, 2, 2, 3],
			]);
			assert.ok(parts.every((part) => part.canEdit));
			assert.deepEqual(matchEditTotal(parts, first.id, { team1Score: 0, team2Score: 4 }), { team1Score: 2, team2Score: 7 });
			assert.deepEqual(matchEditStoredScore(parts[0], { team1Score: 0, team2Score: 4 }), { team1Score: 4, team2Score: 0 });
			assert.deepEqual(matchEditTotal(parts, second.id, { team1Score: 4, team2Score: 2 }), { team1Score: 5, team2Score: 5 });
			assert.deepEqual(matchEditStoredScore(parts[1], { team1Score: 4, team2Score: 2 }), { team1Score: 4, team2Score: 2 });
		});
	}

	it("can start on the first half and switch to a reversed second half", () => {
		const { matches, config, first, second } = fixture();
		const parts = getMatchEditParts(first, matches, config);
		assert.deepEqual(parts.map((part) => [part.team1Score, part.team2Score]), [[3, 1], [3, 2]]);
		assert.equal(parts[1].id, second.id);
		assert.deepEqual(matchEditTotal(parts, second.id, { team1Score: 5, team2Score: 0 }), { team1Score: 8, team2Score: 1 });
		assert.deepEqual(matchEditStoredScore(parts[1], { team1Score: 5, team2Score: 0 }), { team1Score: 0, team2Score: 5 });
	});

	it("aligns same-order halves without swapping the saved score", () => {
		const { matches, config, first, second } = fixture();
		second.player_ids = first.player_ids;
		const parts = getMatchEditParts(second, matches, config);
		assert.deepEqual(matchEditStoredScore(parts[0], { team1Score: 1, team2Score: 2 }), { team1Score: 1, team2Score: 2 });
		assert.deepEqual(matchEditTotal(parts, first.id, { team1Score: 1, team2Score: 2 }), { team1Score: 3, team2Score: 5 });
	});

	it("does not invent a total or enable editing an unplayed half", () => {
		const { matches, config, first, second } = fixture();
		second.status = "pending";
		second.team1_score = second.team2_score = null;
		const parts = getMatchEditParts(first, matches, config);
		assert.equal(parts[1].canEdit, false);
		assert.equal(matchEditTotal(parts, first.id, { team1Score: 0, team2Score: 0 }), null);
		assert.equal(matchEditTotal(parts, first.id, null), null);
	});

	it("keeps ordinary singles and doubles as a single result", () => {
		const { first } = fixture();
		for (const match_type of ["singles", "doubles"] as const) {
			const match = { ...first, match_type };
			const parts = getMatchEditParts(match, [match], null);
			assert.equal(parts.length, 1);
			assert.equal(parts[0].half, null);
			assert.deepEqual(matchEditStoredScore(parts[0], { team1Score: 11, team2Score: 9 }), { team1Score: 11, team2Score: 9 });
		}
	});

	it("accepts zero and rejects partial numbers instead of truncating them", () => {
		assert.equal(parseMatchEditScore("0"), 0);
		assert.equal(parseMatchEditScore("999"), 999);
		for (const text of ["", " ", "-1", "1.5", "2abc", "1e2", "1000"]) {
			assert.equal(parseMatchEditScore(text), null);
		}
	});
});
