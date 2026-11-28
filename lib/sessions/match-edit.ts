import {
	findPairedMatch,
	type TwoHalfSinglesConfig,
	type TwoHalfSinglesMatch,
	type TwoHalfScore,
} from "./two-half-singles";

export type MatchEditPart = {
	id: string;
	roundNumber: number;
	half: 1 | 2 | null;
	team1Score: number | null;
	team2Score: number | null;
	reversed: boolean;
	canEdit: boolean;
};

// Keep the same player columns while switching halves. Only the request is
// converted back to the selected match's stored player order.
export function getMatchEditParts<T extends TwoHalfSinglesMatch & { status?: string }>(
	match: T,
	allMatches: T[],
	config: TwoHalfSinglesConfig | null,
): MatchEditPart[] {
	const storedMatch = allMatches.find((candidate) => candidate.id === match.id) ?? match;
	const paired = config ? findPairedMatch(storedMatch, allMatches, config) : null;
	return (paired ? [storedMatch, paired] : [storedMatch])
		.sort((a, b) => a.round_number - b.round_number)
		.map((part) => {
			const reversed = Boolean(paired) && part.player_ids[0] !== storedMatch.player_ids[0];
			return {
				id: part.id,
				roundNumber: part.round_number,
				half: paired && config ? (part.round_number <= config.halfRoundCount ? 1 : 2) : null,
				team1Score: (reversed ? part.team2_score : part.team1_score) ?? null,
				team2Score: (reversed ? part.team1_score : part.team2_score) ?? null,
				reversed,
				canEdit: part.status === "completed",
			};
		});
}

export function parseMatchEditScore(value: string): number | null {
	if (!/^\d+$/.test(value)) return null;
	const score = Number(value);
	return Number.isInteger(score) && score >= 0 && score <= 999 ? score : null;
}

export function matchEditTotal(
	parts: MatchEditPart[],
	selectedID: string,
	draft: TwoHalfScore | null,
): TwoHalfScore | null {
	if (!parts.some((part) => part.id === selectedID)) return null;
	let team1Score = 0;
	let team2Score = 0;
	for (const part of parts) {
		const score = part.id === selectedID ? draft : part;
		if (score?.team1Score == null || score.team2Score == null) return null;
		team1Score += score.team1Score;
		team2Score += score.team2Score;
	}
	return { team1Score, team2Score };
}

export function matchEditStoredScore(part: MatchEditPart, score: TwoHalfScore): TwoHalfScore {
	return part.reversed
		? { team1Score: score.team2Score, team2Score: score.team1Score }
		: score;
}
