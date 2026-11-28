export type SessionListSummary = {
	id: string;
	player_count: number;
	created_at: string;
	completed_at: string | null;
	status: "active" | "completed";
	total_rounds: number;
	current_round: number | null;
	singles_match_count: number;
	doubles_match_count: number;
	completed_singles_match_count: number;
	completed_doubles_match_count: number;
	best_player_id: string | null;
	best_player_display_name: string | null;
	best_player_avatar: string | null;
	best_player_delta: number | null;
	worst_player_id: string | null;
	worst_player_display_name: string | null;
	worst_player_avatar: string | null;
	worst_player_delta: number | null;
};

export function toSessionCard(session: SessionListSummary) {
	const performer = (kind: "best" | "worst") => {
		const id = session[`${kind}_player_id`];
		const name = session[`${kind}_player_display_name`];
		return id || name ? { id, name, avatar: session[`${kind}_player_avatar`], delta: session[`${kind}_player_delta`] } : null;
	};
	return { ...session, best_player: performer("best"), worst_player: performer("worst") };
}
