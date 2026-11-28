import type { SessionMatch, SessionPlayer, SessionRound } from "./schedule";

const pairKey = (players: SessionPlayer[]) =>
	JSON.stringify(players.map((player) => player.id).sort());

function matchupKeys(matches: SessionMatch[]) {
	return new Set(matches.map((match) => pairKey(match.players)));
}

function sameKeys(left: Set<string>, right: Set<string>) {
	return left.size === right.size && [...left].every((key) => right.has(key));
}

function* permutations<T>(items: T[]): Generator<T[]> {
	if (items.length === 0) {
		yield [];
		return;
	}
	for (let index = 0; index < items.length; index++) {
		const remaining = items.filter((_, other) => other !== index);
		for (const tail of permutations(remaining)) yield [items[index], ...tail];
	}
}

/** Match the native editor: relabel a valid singles rotation, keeping fixed
 * doubles teams, repeat counts, and result-dependent rounds intact. */
export function swapFirstRoundPlayers(
	rounds: SessionRound[],
	players: SessionPlayer[],
	sourceId: string,
	targetId: string,
): SessionRound[] {
	if (sourceId === targetId) return rounds;
	const first = rounds.find((round) => round.roundNumber === 1);
	const source = players.find((player) => player.id === sourceId);
	const target = players.find((player) => player.id === targetId);
	if (
		!first ||
		!source ||
		!target ||
		players.length > 6 ||
		first.matches.some(
			(match) => match.type !== "singles" || match.players.length !== 2,
		)
	) {
		throw new Error("Ova zamena nije moguća. Pokušaj ponovo.");
	}
	const swap = (player: SessionPlayer) =>
		player.id === sourceId ? target : player.id === targetId ? source : player;
	const desiredMatches = first.matches.map((match) => ({
		...match,
		players: match.players.map(swap),
	}));
	const desiredKeys = matchupKeys(desiredMatches);
	const fixedPhaseStart = Math.min(
		...rounds
			.filter((round) =>
				round.matches.some((match) => match.type === "doubles"),
			)
			.map((round) => round.roundNumber),
	);
	const singlesMatches = rounds
		.filter((round) => round.roundNumber < fixedPhaseStart)
		.flatMap((round) => round.matches);
	const originalKeys = matchupKeys(singlesMatches);

	// Exhaustive and bounded to 6! mappings; no random retries or invalid fallback.
	for (const ordering of permutations(players)) {
		const mapping = new Map(
			players.map((player, index) => [player.id, ordering[index]]),
		);
		const remapPlayer = (player: SessionPlayer) =>
			mapping.get(player.id) ?? player;
		const remapMatches = (matches: SessionMatch[]) =>
			matches.map((match) => ({
				...match,
				players: match.players.map(remapPlayer),
			}));
		if (
			!sameKeys(matchupKeys(remapMatches(first.matches)), desiredKeys) ||
			!sameKeys(matchupKeys(remapMatches(singlesMatches)), originalKeys)
		)
			continue;

		return rounds.map((round) => {
			if (round.roundNumber >= fixedPhaseStart) return round;
			const matches =
				round.roundNumber === 1 ? desiredMatches : remapMatches(round.matches);
			const playing = new Set(
				matches.flatMap((match) => match.players.map((player) => player.id)),
			);
			return {
				...round,
				matches,
				restingPlayers: players.filter((player) => !playing.has(player.id)),
			};
		});
	}
	throw new Error(
		"Dubl partneri igraju međusobni singl u završnici. Izaberi drugu zamenu.",
	);
}

export function canSwapFirstRoundPlayers(
	round: SessionRound,
	sourceId: string,
	targetId: string,
	forbiddenPairs: string[][],
) {
	const forbidden = new Set(
		forbiddenPairs.map((pair) => JSON.stringify([...pair].sort())),
	);
	return round.matches.every(
		(match) =>
			!forbidden.has(
				JSON.stringify(
					match.players
						.map((player) =>
							player.id === sourceId
								? targetId
								: player.id === targetId
									? sourceId
									: player.id,
						)
						.sort(),
				),
			),
	);
}
