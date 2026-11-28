import assert from "node:assert/strict";
import test from "node:test";
import { fetchAllQueryPages, fetchQueryByIds } from "../../lib/supabase/pagination";

test("continues past a full Supabase response page", async () => {
	const sourceRows = ["oldest", "older", "newer", "newest"];
	const requestedRanges: Array<[number, number]> = [];

	const rows = await fetchAllQueryPages(
		(from, to) => {
			requestedRanges.push([from, to]);
			return Promise.resolve({
				data: sourceRows.slice(from, to + 1),
				error: null,
			});
		},
		2,
	);

	assert.deepEqual(rows, sourceRows);
	assert.deepEqual(requestedRanges, [
		[0, 1],
		[2, 3],
		[4, 5],
	]);
});

test("ID lookups bound URLs, deduplicate IDs, and paginate each response", async () => {
	const ids = Array.from({ length: 405 }, (_, index) => String(index));
	const requests: number[] = [];
	const rows = await fetchQueryByIds([...ids, ...ids], (chunk, from, to) => {
		requests.push(chunk.length);
		const data = chunk.flatMap(id => Array.from({ length: 11 }, (_, i) => `${id}:${i}`));
		return Promise.resolve({ data: data.slice(from, to + 1), error: null });
	});
	assert.equal(rows.length, 405 * 11);
	assert.equal(new Set(rows).size, rows.length);
	assert.ok(requests.every(length => length <= 100));
	assert.ok(requests.length > 5);
});

test("stops after a partial final page", async () => {
	let requests = 0;

	const rows = await fetchAllQueryPages(
		(from, to) => {
			requests += 1;
			return Promise.resolve({
				data: [1, 2, 3].slice(from, to + 1),
				error: null,
			});
		},
		2,
	);

	assert.deepEqual(rows, [1, 2, 3]);
	assert.equal(requests, 2);
});
