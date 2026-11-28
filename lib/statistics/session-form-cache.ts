import { unstable_cache } from "next/cache";
import { createAdminClient } from "@/lib/supabase/admin";
import { fetchAllQueryPages } from "@/lib/supabase/pagination";
import { loadSessionForms, type SessionRevision, type FormInput } from "./session-form-loader";
import type { RecentFormMaps } from "./session-form";

/** Persist per-session aggregates; rebuilding the response reads no old match rows. */
const readCachedRecentFormMaps = unstable_cache(
	async (_latestCompletedSessionId: string | null) => {
		const admin = createAdminClient();
		const sessions = await fetchAllQueryPages<SessionRevision>((from, to) => admin.from("sessions")
			.select("id, created_at, completed_at, player_count, statistics_revision, statistics_session_forms(statistics_revision, baseline_revision, payload_version, payload)")
			.eq("status", "completed").order("created_at").order("id").range(from, to)
			.returns<SessionRevision[]>());
		return loadSessionForms(sessions, {
			async loadInputs(sessionIds) {
				const { data, error } = await admin.rpc("get_statistics_session_form_inputs", { p_session_ids: sessionIds });
				if (error) throw error;
				return (data ?? []) as Array<{ session_id: string; inputs: FormInput }>;
			},
			async saveForms(records) {
				const { error } = await admin.from("statistics_session_forms").upsert(records, { onConflict: "session_id" });
				if (error) throw error;
			},
		});
	},
	["statistics-recent-session-form-v7"],
	{ revalidate: 60, tags: ["statistics"] },
);

// The three ranking categories can miss the same cache simultaneously. Share
// that work within a server worker; only authenticated routes call this loader.
const pendingForms = new Map<string | null, Promise<RecentFormMaps>>();
export function getCachedRecentFormMaps(latestSessionId: string | null) {
	const existing = pendingForms.get(latestSessionId);
	if (existing) return existing;
	const pending = readCachedRecentFormMaps(latestSessionId).finally(() => {
		if (pendingForms.get(latestSessionId) === pending) pendingForms.delete(latestSessionId);
	});
	pendingForms.set(latestSessionId, pending);
	return pending;
}
