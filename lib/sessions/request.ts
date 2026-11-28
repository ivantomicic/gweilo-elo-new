import type { SessionCreationBody, SessionCreationPlayer } from "./creation";

function requestPlayer(player: SessionCreationPlayer): SessionCreationPlayer {
	return {
		id: player.id,
		name: player.name,
		avatar: null,
		isPlaceholder: player.isPlaceholder === true,
	};
}

/** Avatars are display data; repeating embedded photos can exceed HTTP limits. */
export function buildSessionCreationRequest(body: SessionCreationBody): SessionCreationBody {
	return {
		...body,
		players: body.players?.map(requestPlayer),
		rounds: body.rounds?.map((round) => ({
			id: round.id,
			roundNumber: round.roundNumber,
			isDynamic: round.isDynamic,
			dynamicNote: round.dynamicNote,
			restingPlayers: round.restingPlayers?.map(requestPlayer),
			matches: round.matches.map((match) => ({
				type: match.type,
				players: match.players.map(requestPlayer),
			})),
		})),
	};
}
