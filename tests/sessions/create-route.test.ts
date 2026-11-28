import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";
import { ModuleKind, transpileModule } from "typescript";
import * as creation from "../../lib/sessions/creation";
import * as schedule from "../../lib/sessions/schedule";

const players = [1, 2].map((index) => ({
	id: `00000000-0000-4000-8000-${String(index).padStart(12, "0")}`,
	name: `Player ${index}`,
	avatar: null,
}));
const sessionId = "10000000-0000-4000-8000-000000000001";

function loadRoute(state: "created" | "replayed" | "active_exists") {
	const pendingEffects: Array<() => Promise<void>> = [];
	let deliveries = 0;
	let releaseDelivery!: () => void;
	const delivery = new Promise<void>((resolve) => { releaseDelivery = resolve; });
	const send = () => { deliveries += 1; return delivery; };
	const query = {
		select: () => query,
		eq: () => query,
		order: () => query,
		limit: () => query,
		maybeSingle: async () => ({ data: null, error: null }),
	};
	const dependencies: Record<string, unknown> = {
		"next/server": {
			after: (effect: () => Promise<void>) => pendingEffects.push(effect),
			NextResponse: { json: Response.json },
		},
		"@/lib/elo/double-teams": { getOrCreateDoubleTeam: async () => "team" },
		"@/lib/sessions/creation": creation,
		"@/lib/sessions/schedule": schedule,
		"@/lib/sessions/round5-team": {},
		"@/lib/notifications/events": { notifySessionStarted: send },
		"@/lib/live-activities/service": { startSessionLiveActivitySafely: send },
		"@/lib/auth/roles": { canStartSession: () => true },
		"@/lib/supabase/admin": {
			verifyUser: async () => ({ userId: players[0].id, role: "admin" }),
			createAdminClient: () => ({
				from: () => query,
				rpc: async () => ({ data: { state, sessionId }, error: null }),
			}),
		},
	};
	const exports: { POST?: (request: Request) => Promise<Response> } = {};
	const source = readFileSync("app/api/sessions/route.ts", "utf8");
	runInNewContext(transpileModule(source, {
		compilerOptions: { module: ModuleKind.CommonJS },
	}).outputText, {
		exports,
		console,
		require: (name: string) => {
			assert.ok(name in dependencies, `Unexpected route dependency: ${name}`);
			return dependencies[name];
		},
	});
	return {
		post: () => exports.POST!(new Request("https://example.test/api/sessions", {
			method: "POST",
			headers: { "Idempotency-Key": "20000000-0000-4000-8000-000000000001" },
			body: JSON.stringify({ players, rounds: schedule.generateSchedule(players) }),
		})),
		pendingEffects,
		deliveries: () => deliveries,
		releaseDelivery,
	};
}

test("creation returns its saved session before notification delivery", { timeout: 2000 }, async () => {
	const route = loadRoute("created");
	const response = await route.post();
	assert.equal(response.status, 201);
	assert.equal((await response.json()).sessionId, sessionId);
	assert.equal(route.deliveries(), 0);
	assert.equal(route.pendingEffects.length, 1);
	const effects = route.pendingEffects[0]();
	assert.equal(route.deliveries(), 2);
	route.releaseDelivery();
	await effects;
});

test("replays and active-session conflicts do not send duplicate notifications", async () => {
	for (const state of ["replayed", "active_exists"] as const) {
		const route = loadRoute(state);
		const response = await route.post();
		assert.equal(response.status, state === "replayed" ? 200 : 409);
		const body = await response.json();
		assert.equal(state === "replayed" ? body.sessionId : body.activeSessionId, sessionId);
		assert.equal(route.pendingEffects.length, 0);
		assert.equal(route.deliveries(), 0);
	}
});
