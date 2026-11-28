import { createAdminClient } from "@/lib/supabase/admin";
import { fetchAllQueryPages } from "@/lib/supabase/pagination";

/** The database projection follows auth metadata changes in the same transaction. */
export async function getRankedPlayerIds(): Promise<Set<string>> {
	const admin = createAdminClient();
	const rows = await fetchAllQueryPages<{ player_id: string }>((from, to) =>
		admin.from("ranking_account_eligibility").select("player_id")
			.eq("eligible", true).order("player_id").range(from, to),
	);
	return new Set(rows.map(row => row.player_id));
}
