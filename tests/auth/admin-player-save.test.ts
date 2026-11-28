import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";
import { createClient } from "@supabase/supabase-js";
import { ModuleKind, transpileModule } from "typescript";
import * as roles from "../../lib/auth/roles";
import * as schedule from "../../lib/no-shows/sessions-per-week";
import * as avatars from "../../lib/profile-avatar";

const playerId = "abcdef01-2345-4678-9abc-def012345678";
const source = readFileSync("app/api/admin/users/[userId]/route.ts", "utf8");
const compiled = transpileModule(source, {
	compilerOptions: { module: ModuleKind.CommonJS },
}).outputText;

function playerEditor() {
	const user = {
		id: playerId, email: "player@example.test",
		user_metadata: { display_name: "Original" }, app_metadata: { role: "user" },
	};
	const profile = { display_name: "Original", email: user.email, avatar_url: null };
	const requests: string[] = [];
	const client = createClient("https://fixture.invalid", "fixture", {
		auth: { persistSession: false, autoRefreshToken: false },
		global: {
			fetch: async (input, init) => {
				const url = new URL(String(input));
				const method = init?.method ?? "GET";
				requests.push(method + " " + url.pathname);
				if (url.pathname === "/auth/v1/admin/users/" + playerId) {
					if (method === "PUT") Object.assign(user, JSON.parse(String(init?.body)));
					else assert.equal(method, "GET");
					return Response.json(user);
				}
				if (url.pathname === "/rest/v1/profiles") {
					if (method === "GET") {
						assert.equal(url.searchParams.get("id"), "eq." + playerId);
						return Response.json([profile]);
					}
					assert.equal(method, "POST");
					const row = JSON.parse(String(init?.body));
					assert.equal(row.id, playerId);
					Object.assign(profile, row);
				} else if (url.pathname === "/rest/v1/player_schedule_settings") {
					if (method === "GET") return Response.json([]);
					assert.equal(method, "DELETE");
				} else {
					assert.equal(url.pathname, "/rest/v1/rivalry_mission_snapshots");
					assert.equal(method, "DELETE");
				}
				return new Response(null, { status: 204 });
			},
		},
	});
	const modules: Record<string, unknown> = {
		"next/server": { NextResponse: Response },
		"next/cache": { revalidateTag() {} },
		"@/lib/supabase/admin": { verifyAdmin: async () => "admin", createAdminClient: () => client },
		"@/lib/auth/roles": roles, "@/lib/profile-avatar": avatars,
		"@/lib/no-shows/sessions-per-week": schedule,
	};
	type Patch = (req: Request, props: { params: Promise<{ userId: string }> }) => Promise<Response>;
	const route = {} as { PATCH: Patch };
	runInNewContext(compiled, { exports: route, console, require: (name: string) => modules[name] });
	return {
		user, profile, requests,
		save(id: string, fields: Record<string, unknown>) {
			const request = new Request("https://example.test/api/admin/users/" + id, {
				method: "PATCH", body: JSON.stringify(fields),
			});
			return route.PATCH(request, { params: Promise.resolve({ userId: id }) });
		},
	};
}

test("native and web player edits persist the name in Auth and the profile", async () => {
	const editor = playerEditor();
	const edits = [
		{ id: playerId.toUpperCase(), fields: { name: "Native edit", email: editor.user.email, role: "user", sessionsPerWeek: null } },
		{ id: playerId, fields: { name: "Web edit" } },
	];
	for (const { id, fields } of edits) {
		const result = await editor.save(id, fields);
		assert.equal(result.status, 200);
		assert.equal((await result.json()).user.name, fields.name);
		assert.equal(editor.user.user_metadata.display_name, fields.name);
		assert.equal(editor.profile.display_name, fields.name);
	}
});

test("an invalid player ID returns a client error before reading or writing player data", async () => {
	const editor = playerEditor();
	const result = await editor.save("invalid", { name: "New name" });
	assert.equal(result.status, 400);
	assert.deepEqual(editor.requests, []);
});
