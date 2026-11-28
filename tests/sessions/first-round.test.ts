import assert from "node:assert/strict";
import { describe, it } from "node:test";
import {
	canSwapFirstRoundPlayers,
	swapFirstRoundPlayers,
} from "../../lib/sessions/first-round";
import {
	generateSchedule,
	type SessionPlayer,
	type SessionRound,
} from "../../lib/sessions/schedule";

const roster: SessionPlayer[] = Array.from({ length: 6 }, (_, index) => ({
	id: String(index),
	name: `Player ${index}`,
	avatar: null,
	isPlaceholder: index === 0,
}));

function coverage(rounds: SessionRound[]) {
	const counts: Record<string, number> = {};
	for (const match of rounds.flatMap((round) => round.matches)) {
		if (match.type === "singles") {
			const key = match.players
				.map((player) => player.id)
				.sort()
				.join(":");
			counts[key] = (counts[key] ?? 0) + 1;
		}
	}
	return counts;
}

describe("first-round schedule editing", () => {
	for (let count = 2; count <= 6; count++) {
		for (const format of ["mixed", "singles"] as const) {
			it(`preserves coverage, fixed phases, and valid rounds for every ${count}-player ${format} swap`, () => {
				const players = roster.slice(0, count);
				const rounds = generateSchedule(players, {
					fourPlayerFormat: format,
					sixPlayerFormat: format,
				});
				const original = structuredClone(rounds);
				const forbidden =
					count === 6 && format === "mixed"
						? [
								["0", "1"],
								["2", "3"],
								["4", "5"],
							]
						: [];
				const fixedStart =
					rounds.find((round) =>
						round.matches.some((match) => match.type === "doubles"),
					)?.roundNumber ?? Infinity;
				for (const source of players) {
					for (const target of players) {
						if (
							!canSwapFirstRoundPlayers(
								rounds[0],
								source.id,
								target.id,
								forbidden,
							)
						) {
							assert.throws(
								() =>
									swapFirstRoundPlayers(rounds, players, source.id, target.id),
								/Dubl partneri/,
							);
							continue;
						}
						const edited = swapFirstRoundPlayers(
							rounds,
							players,
							source.id,
							target.id,
						);
						assert.deepEqual(
							edited[0].matches.map((match) =>
								match.players.map((player) => player.id),
							),
							rounds[0].matches.map((match) =>
								match.players.map((player) =>
									player.id === source.id
										? target.id
										: player.id === target.id
											? source.id
											: player.id,
								),
							),
						);
						assert.deepEqual(coverage(edited), coverage(rounds));
						assert.equal(edited.length, rounds.length);
						for (const [index, round] of edited.entries()) {
							const playing = round.matches.flatMap((match) =>
								match.players.map((player) => player.id),
							);
							assert.equal(new Set(playing).size, playing.length);
							if (round.roundNumber >= fixedStart)
								assert.strictEqual(round, rounds[index]);
						}
						const restored = swapFirstRoundPlayers(
							edited,
							players,
							target.id,
							source.id,
						);
						assert.deepEqual(restored[0].matches, rounds[0].matches);
						assert.deepEqual(coverage(restored), coverage(rounds));
					}
				}
				assert.deepEqual(
					rounds,
					original,
					"Editing must not mutate the current preview",
				);
			});
		}
	}

	for (const count of [3, 5]) {
		it(`swaps a resting player into a ${count}-player opening match`, () => {
			const players = roster.slice(0, count);
			const rounds = generateSchedule(players);
			const playing = rounds[0].matches.flatMap((match) => match.players);
			const resting = players.find((player) => !playing.includes(player))!;
			const edited = swapFirstRoundPlayers(
				rounds,
				players,
				resting.id,
				playing[0].id,
			);
			assert.ok(
				edited[0].matches.flatMap((match) => match.players).includes(resting),
			);
			assert.deepEqual(edited[0].restingPlayers, [playing[0]]);
		});
	}

	it("rejects unknown players without modifying the preview", () => {
		const players = roster.slice(0, 4);
		const rounds = generateSchedule(players);
		assert.throws(
			() => swapFirstRoundPlayers(rounds, players, "unknown", "0"),
			/Ova zamena/,
		);
	});
});
