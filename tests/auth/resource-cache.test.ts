import assert from "node:assert/strict";
import test from "node:test";
import { createResourceCache } from "../../lib/client/resource-cache";

test("overlapping and forced refreshes share one in-flight request", async () => {
	const cache = createResourceCache();
	let calls = 0;
	let resolve!: (value: string) => void;
	const loader = () => { calls++; return new Promise<string>(done => { resolve = done; }); };
	const first = cache.load("user:rankings", loader, 60_000);
	const second = cache.load("user:rankings", loader, 60_000, true);
	await Promise.resolve();
	resolve("fresh");
	assert.deepEqual(await Promise.all([first, second]), ["fresh", "fresh"]);
	assert.equal(calls, 1);
});

test("TTL, forced reloads, and account scopes do not leak stale values", async () => {
	let time = 100;
	const cache = createResourceCache(() => time);
	let calls = 0;
	const load = () => Promise.resolve(++calls);
	assert.equal(await cache.load("a:rankings", load, 60), 1);
	assert.equal(await cache.load("a:rankings", load, 60), 1);
	assert.equal(await cache.load("b:rankings", load, 60), 2);
	time += 60;
	assert.equal(await cache.load("a:rankings", load, 60), 3);
	assert.equal(await cache.load("a:rankings", load, 60, true), 4);
});

test("a late response cannot overwrite data loaded after mutation invalidation", async () => {
	const cache = createResourceCache();
	let resolve!: (value: string) => void;
	const old = cache.load("a:rankings", () => new Promise<string>(done => { resolve = done; }), 60_000);
	await Promise.resolve();
	cache.clear();
	assert.equal(await cache.load("a:rankings", () => Promise.resolve("new"), 60_000), "new");
	resolve("old");
	await old;
	assert.equal(await cache.load("a:rankings", () => Promise.resolve("unexpected"), 60_000), "new");
});

test("failed requests can be retried immediately", async () => {
	const cache = createResourceCache();
	await assert.rejects(cache.load("a:rankings", () => Promise.reject(new Error("offline")), 60_000));
	assert.equal(await cache.load("a:rankings", () => Promise.resolve("online"), 60_000), "online");
});
