import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, verifyModOrAdmin } from "@/lib/supabase/admin";
import { fetchAllQueryPages } from "@/lib/supabase/pagination";

export async function GET(request: NextRequest) {
	const headers = { "Cache-Control": "private, no-store", Vary: "Authorization" };
	if (!await verifyModOrAdmin(request.headers.get("authorization"))) {
		return NextResponse.json({ error: "Moderator access required" }, { status: 401, headers });
	}
	try {
		const client = createAdminClient();
		const users = await fetchAllQueryPages((from, to) =>
			client.rpc("get_session_picker_players").range(from, to));
		return NextResponse.json({ users }, { headers });
	} catch (error) {
		console.error("Could not load session players", error);
		return NextResponse.json({ error: "Could not load players" }, { status: 500, headers });
	}
}
