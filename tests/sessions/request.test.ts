import assert from "node:assert/strict";
import test from "node:test";
import { buildSessionCreationRequest } from "../../lib/sessions/request";
import { buildAtomicSessionPayload, validateSessionCreation } from "../../lib/sessions/creation";
import { generateSchedule } from "../../lib/sessions/schedule";

const embeddedAvatar = `data:image/jpeg;base64,${"A".repeat(2_145_000)}`;
const players = Array.from({ length: 6 }, (_, index) => ({
	id: `00000000-0000-4000-8000-${String(index + 1).padStart(12, "0")}`,
	name: `Player ${index + 1}`,
	avatar: index === 0 ? embeddedAvatar : null,
}));

test("embedded avatars cannot inflate session requests across player counts and formats", () => {
	for (const count of [2, 3, 4, 5, 6]) {
		for (const format of ["singles", "mixed"] as const) {
			const selected = players.slice(0, count);
			const options = { fourPlayerFormat: format, sixPlayerFormat: format };
			const rounds = generateSchedule(selected, options);
			const compact = buildSessionCreationRequest({
				playerCount: count, players: selected, rounds, ...options,
			});
			const json = JSON.stringify(compact);
			assert.ok(Buffer.byteLength(json) < 20_000, `${count} players, ${format}`);
			assert.ok(!json.includes("data:image"));
			assert.equal(validateSessionCreation({
				players: compact.players!, rounds: compact.rounds!, playerCount: count,
			}), null);
			assert.deepEqual(
				compact.rounds!.map((round) => round.matches.map((match) => match.players.map((player) => player.id))),
				rounds.map((round) => round.matches.map((match) => match.players.map((player) => player.id))),
			);
			assert.equal(selected[0].avatar, embeddedAvatar);
		}
	}
	assert.ok(Buffer.byteLength(JSON.stringify({ players, rounds: generateSchedule(players) })) > 4_500_000);
});

test("compaction preserves guest rating rules and dynamic schedule metadata", async () => {
	const selected = players.map((player, index) => ({ ...player, isPlaceholder: index === 5 }));
	const rounds = generateSchedule(selected);
	rounds[0].restingPlayers = [selected[0]];
	const compact = buildSessionCreationRequest({ players: selected, rounds });
	const resolveTeam = async (left: string, right: string) => `${left}:${right}`;
	assert.deepEqual(
		await buildAtomicSessionPayload({ players: compact.players!, rounds: compact.rounds!, resolveTeam }),
		await buildAtomicSessionPayload({ players: selected, rounds, resolveTeam }),
	);
	assert.equal(compact.rounds![0].restingPlayers![0].avatar, null);
	assert.equal(compact.rounds![6].isDynamic, rounds[6].isDynamic);
	assert.deepEqual(compact.rounds![6].dynamicNote, rounds[6].dynamicNote);
});
