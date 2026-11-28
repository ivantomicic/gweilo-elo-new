// Each side uses its own ordered player index. A ninth session terminates the
// merge, even when one player always occupied the same side of the scoreboard.
export async function recentSessionHistory<T extends {
	created_at: string; match_id: string; session_matches: { session_id: string };
}>(
	fetchPage: (side: "player1_id" | "player2_id", offset: number, size: number) => Promise<T[]>,
	observeWidgetPoint?: (record: T) => void,
) {
	const size = 24;
	async function* records(side: "player1_id" | "player2_id"): AsyncGenerator<T, undefined> {
		for (let offset = 0; ; offset += size) {
			const page = await fetchPage(side, offset, size);
			yield* page;
			if (page.length < size) return undefined;
		}
	}

	const streams = [records("player1_id"), records("player2_id")];
	const heads = await Promise.all(streams.map(stream => stream.next()));
	const sessions = new Set<string>();
	const rows: T[] = [];
	let observed = 0;
	while (!heads[0].done || !heads[1].done) {
		const a = heads[0].value;
		const b = heads[1].value;
		const index = !b || (a && (a.created_at > b.created_at ||
			(a.created_at === b.created_at && a.match_id >= b.match_id))) ? 0 : 1;
		const row = heads[index].value!;
		sessions.add(row.session_matches.session_id);
		if (sessions.size <= 8) rows.push(row);
		if (observeWidgetPoint && observed < 80) {
			observeWidgetPoint(row);
			observed++;
		}
		if (sessions.size > 8 && (!observeWidgetPoint || observed === 80)) break;
		heads[index] = await streams[index].next();
	}
	return rows.reverse();
}
