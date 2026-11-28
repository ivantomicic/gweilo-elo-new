import { after, NextRequest, NextResponse } from "next/server";
import { getOrCreateDoubleTeam } from "@/lib/elo/double-teams";
import {
	buildAtomicSessionPayload,
	isValidIdempotencyKey,
	type SessionCreationBody,
	validateSessionCreation,
} from "@/lib/sessions/creation";
import {
	generateSchedule,
	getSixPlayerCandidateTeams,
} from "@/lib/sessions/schedule";
import {
	getPreferredRound5SinglesTeam,
	loadRecentRound5SinglesPairs,
} from "@/lib/sessions/round5-team";
import { notifySessionStarted } from "@/lib/notifications/events";
import { startSessionLiveActivitySafely } from "@/lib/live-activities/service";
import { createAdminClient, verifyUser } from "@/lib/supabase/admin";
import { canStartSession } from "@/lib/auth/roles";

export const dynamic = "force-dynamic";

type AtomicCreationResult = {
	state: "created" | "replayed" | "active_exists";
	sessionId: string;
};

/** Compact, club-wide session list; no per-match rows leave the database. */
export async function GET(request: NextRequest) {
	const headers = { "Cache-Control": "no-store", Vary: "Authorization" };
	try {
		if (!await verifyUser(request.headers.get("authorization"))) {
			return NextResponse.json({ error: "Unauthorized" }, { status: 401, headers });
		}
		const params = request.nextUrl.searchParams;
		const limit = Number(params.get("limit") ?? 30);
		const offset = Number(params.get("offset") ?? 0);
		const status = params.get("status");
		const sessionId = params.get("id");
		if ((sessionId !== null && !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(sessionId)) ||
			!Number.isSafeInteger(limit) || limit < 1 || limit > 100 ||
			!Number.isSafeInteger(offset) || offset < 0 ||
			(status !== null && !["active", "completed"].includes(status))) {
			return NextResponse.json({ error: "Invalid pagination or status" }, { status: 400, headers });
		}
		const { data, error } = await createAdminClient().rpc(sessionId ? "get_filtered_session_summaries" : "get_session_list_summaries", {
			...(sessionId && { p_session_id: sessionId }),
			p_limit: limit, p_offset: offset, p_status: status,
		});
		if (error) throw error;
		return NextResponse.json({ sessions: data ?? [] }, { headers });
	} catch (error) {
		console.error("Could not load session summaries:", error);
		return NextResponse.json({ error: "Failed to fetch sessions" }, { status: 500, headers });
	}
}

/**
 * POST /api/sessions
 *
 * Creates and immediately starts a session. Custom/future dates are not
 * supported. Mods and admins only. The database atomically inserts the session,
 * players, matches, and idempotency record while enforcing one active session.
 */
export async function POST(request: NextRequest) {
	try {
		const auth = await verifyUser(request.headers.get("authorization"));
		if (!auth) {
			return NextResponse.json(
				{ error: "Unauthorized. Authentication required." },
				{ status: 401 },
			);
		}
		if (!canStartSession(auth.role)) {
			return NextResponse.json(
				{ error: "Only admins and mods can start sessions." },
				{ status: 403 },
			);
		}

		const idempotencyKey = request.headers.get("idempotency-key");
		if (!isValidIdempotencyKey(idempotencyKey)) {
			return NextResponse.json(
				{ error: "A valid Idempotency-Key header is required." },
				{ status: 400 },
			);
		}

		const body = (await request.json()) as SessionCreationBody;
		if (body.createdAt !== undefined) {
			return NextResponse.json(
				{ error: "Custom session dates are not supported." },
				{ status: 400 },
			);
		}

		const players = body.players ?? [];
		const playerCount = body.playerCount ?? players.length;
		let rounds = body.rounds;
		const adminClient = createAdminClient();

		const { data: replay } = await adminClient
			.from("session_creation_requests")
			.select("session_id")
			.eq("created_by", auth.userId)
			.eq("idempotency_key", idempotencyKey)
			.maybeSingle();
		if (replay?.session_id) {
			return NextResponse.json({
				sessionId: replay.session_id,
				message: "Session already created successfully",
				rounds: rounds ?? [],
				replayed: true,
			});
		}

		const { data: activeSession } = await adminClient
			.from("sessions")
			.select("id")
			.eq("status", "active")
			.order("created_at", { ascending: false })
			.limit(1)
			.maybeSingle();
		if (activeSession) {
			return NextResponse.json(
				{
					error: "A session is already active.",
					activeSessionId: activeSession.id,
				},
				{ status: 409 },
			);
		}

		if (!rounds) {
			let sixPlayerRound5SinglesTeam;
			const candidateTeams =
				body.sixPlayerFormat === "singles"
					? null
					: getSixPlayerCandidateTeams(players);
			if (candidateTeams) {
				const recentPairs = await loadRecentRound5SinglesPairs(
					adminClient,
					auth.userId,
				);
				sixPlayerRound5SinglesTeam = getPreferredRound5SinglesTeam(
					candidateTeams,
					recentPairs,
				);
			}
			rounds = generateSchedule(players, {
				fourPlayerFormat: body.fourPlayerFormat,
				sixPlayerFormat: body.sixPlayerFormat,
				sixPlayerRound5SinglesTeam,
			});
		}

		const validationError = validateSessionCreation({
			players,
			rounds,
			playerCount,
		});
		if (validationError) {
			return NextResponse.json(
				{ error: validationError },
				{ status: 400 },
			);
		}

		const atomicPayload = await buildAtomicSessionPayload({
			players,
			rounds,
			resolveTeam: getOrCreateDoubleTeam,
		});
		const { data, error } = await adminClient.rpc("create_session_atomic", {
			p_created_by: auth.userId,
			p_idempotency_key: idempotencyKey,
			p_players: atomicPayload.players,
			p_matches: atomicPayload.matches,
		});
		if (error) {
			console.error("Atomic session creation failed:", error);
			return NextResponse.json(
				{ error: "Failed to create session." },
				{ status: 500 },
			);
		}

		const result = data as AtomicCreationResult;
		if (result.state === "active_exists") {
			return NextResponse.json(
				{
					error: "A session is already active.",
					activeSessionId: result.sessionId,
				},
				{ status: 409 },
			);
		}

		if (result.state === "created") {
			// A saved session must open before notification delivery finishes.
			after(async () => {
				await Promise.all([
					notifySessionStarted({
						sessionId: result.sessionId,
						playerCount,
						createdBy: auth.userId,
					}),
					startSessionLiveActivitySafely(result.sessionId),
				]).catch((error) => {
					console.error("Post-response session notifications failed:", error);
				});
			});
		}

		return NextResponse.json(
			{
				sessionId: result.sessionId,
				message:
					result.state === "replayed"
						? "Session already created successfully"
						: "Session created successfully",
				rounds,
				replayed: result.state === "replayed",
			},
			{ status: result.state === "created" ? 201 : 200 },
		);
	} catch (error) {
		console.error("Unexpected error in POST /api/sessions:", error);
		return NextResponse.json(
			{ error: "Internal server error" },
			{ status: 500 },
		);
	}
}
