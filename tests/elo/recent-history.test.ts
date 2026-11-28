import test from "node:test";
import assert from "node:assert/strict";
import { recentSessionHistory } from "../../lib/elo/recent-history";

test("Home merges both player positions and stops at eight sessions; the watch gets its last 80 ratings", async () => {
	const newest = Array.from({ length: 5_000 }, (_, index) => ({
		created_at: new Date(2026, 0, 1, 0, 0, 5_000 - index).toISOString(),
		match_id: String(5_000 - index),
		session_matches: { session_id: String(Math.floor(index / 3)) },
	}));
	const sideA = newest.filter((_, index) => index % 3 === 0);
	const sideB = newest.filter((_, index) => index % 3 !== 0);
	let read = 0;
	const fetch = async (side: "player1_id" | "player2_id", offset: number, size: number) => {
		const page = (side === "player1_id" ? sideA : sideB).slice(offset, offset + size);
		read += page.length;
		return page;
	};
	assert.deepEqual(await recentSessionHistory(fetch), newest.slice(0, 24).reverse());
	assert.equal(read, 48);
	const widget: string[] = [];
	const trend = await recentSessionHistory(fetch, row => widget.push(row.match_id));
	assert.deepEqual(trend, newest.slice(0, 24).reverse());
	assert.deepEqual(widget, newest.slice(0, 80).map(row => row.match_id));
});

test("Home includes every match in a long eighth session and accepts an empty history", async () => {
	const rows = Array.from({ length: 100 }, (_, i) => ({
		created_at: String(100 - i).padStart(3, "0"), match_id: String(i),
		session_matches: { session_id: String(Math.min(i, 7)) },
	}));
	assert.deepEqual(await recentSessionHistory(async (side, offset, limit) =>
		side === "player2_id" ? rows.slice(offset, offset + limit) : []), [...rows].reverse());
	assert.deepEqual(await recentSessionHistory(async () => []), []);
});
