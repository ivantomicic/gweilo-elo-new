import { NextRequest, NextResponse } from "next/server";
import { createAdminClient, verifyAdmin } from "@/lib/supabase/admin";
import { fetchAllQueryPages } from "@/lib/supabase/pagination";

export async function GET(request: NextRequest) {
	const headers = { "Cache-Control": "private, no-store", Vary: "Authorization" };
	if (!await verifyAdmin(request.headers.get("authorization"))) {
		return NextResponse.json({ error: "Admin access required" }, { status: 401, headers });
	}
	try {
		const client = createAdminClient();
		const users = await fetchAllQueryPages((from, to) =>
			client.rpc("get_activity_identities").range(from, to));
		return NextResponse.json({ users }, { headers });
	} catch (error) {
		console.error("Could not load activity identities", error);
		return NextResponse.json({ error: "Could not load activity identities" }, { status: 500, headers });
	}
}
