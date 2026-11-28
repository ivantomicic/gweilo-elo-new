import { NextRequest, NextResponse } from "next/server";
import { revalidateTag } from "next/cache";
import { createAdminClient, verifyAdmin } from "@/lib/supabase/admin";
import { getManagedRoleFromAuthUser } from "@/lib/auth/roles";
import {
	getEffectiveAvatar,
	getProviderAvatarFromMetadata,
} from "@/lib/profile-avatar";
import {
	type SessionsPerWeek,
	parseSessionsPerWeek,
} from "@/lib/no-shows/sessions-per-week";

const VALID_ROLES = ["user", "mod", "admin", "guest"] as const;
const ACCESS_BAN_DURATION = "876000h";
const MISSION_SNAPSHOT_TABLE = "rivalry_mission_snapshots";
type ValidRole = (typeof VALID_ROLES)[number];

type CurrentProfile = {
	display_name: string | null;
	avatar_url: string | null;
	manual_avatar_url?: string | null;
	provider_avatar_url?: string | null;
	email: string | null;
};

function isMissingProfileAvatarColumnError(
	error: { code?: string; message?: string } | null,
) {
	const message = error?.message?.toLowerCase() || "";

	return (
		error?.code === "42703" ||
		error?.code === "PGRST204" ||
		message.includes("manual_avatar_url") ||
		message.includes("provider_avatar_url")
	);
}

/**
 * PATCH /api/admin/users/[userId]
 *
 * Update user data (admin-only)
 *
 * Security:
 * - Verifies admin role via JWT token
 * - Uses service role key server-side
 * - Can update: name, email, avatar_url, role, sessions_per_week
 *
 * Update Behavior:
 * - Display name → updates user_metadata.display_name
 * - Email → uses Supabase email update (requires confirmation)
 * - Avatar → updates user_metadata.avatar_url (assumes URL is already uploaded)
 * - Role → updates app_metadata.role (admin, mod, user, or guest)
 * - Sessions per week → updates public.player_schedule_settings
 *
 * Limitations:
 * - Email changes require confirmation (Supabase sends confirmation email)
 * - Avatar URL must be provided (upload should happen separately if needed)
 */
export async function PATCH(request: NextRequest, props: { params: Promise<{ userId: string }> }) {
	try {
		// Verify admin access
		const authHeader = request.headers.get("authorization");
		const adminUserId = await verifyAdmin(authHeader);

		if (!adminUserId) {
			return NextResponse.json(
				{ error: "Unauthorized. Admin access required." },
				{ status: 401 },
			);
		}

		// Foundation serializes UUIDs in uppercase. Supabase Auth requires lowercase.
		const userId = (await props.params).userId.toLowerCase();
		if (!/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/.test(userId)) {
			return NextResponse.json({ error: "Invalid player ID" }, { status: 400 });
		}
		const body = await request.json();
		const { name, email, avatar, role, sessionsPerWeek, accessDisabled } = body;

		// Validate input
		if (
			!name &&
			!email &&
			avatar === undefined &&
			role === undefined &&
			sessionsPerWeek === undefined &&
			accessDisabled === undefined
		) {
			return NextResponse.json(
				{
					error: "At least one field (name, email, avatar, role, sessionsPerWeek, accessDisabled) must be provided",
				},
				{ status: 400 },
			);
		}

		// Validate role if provided
		if (role !== undefined && !VALID_ROLES.includes(role)) {
			return NextResponse.json(
				{
					error: `Invalid role. Must be one of: ${VALID_ROLES.join(", ")}`,
				},
				{ status: 400 },
			);
		}

		if (
			accessDisabled !== undefined &&
			typeof accessDisabled !== "boolean"
		) {
			return NextResponse.json(
				{ error: "accessDisabled must be a boolean" },
				{ status: 400 },
			);
		}

		if (accessDisabled === true && userId === adminUserId) {
			return NextResponse.json(
				{ error: "You cannot remove your own platform access" },
				{ status: 400 },
			);
		}

		const parsedSessionsPerWeek =
			sessionsPerWeek === undefined || sessionsPerWeek === null
				? sessionsPerWeek ?? null
				: parseSessionsPerWeek(sessionsPerWeek);

		if (
			sessionsPerWeek !== undefined &&
			sessionsPerWeek !== null &&
			parsedSessionsPerWeek === null
		) {
			return NextResponse.json(
				{
					error: "Invalid sessionsPerWeek. Must be null or an integer between 1 and 4.",
				},
				{ status: 400 },
			);
		}

		const adminClient = createAdminClient();
		const needsAuthMetadataUpdate =
			name !== undefined || role !== undefined || accessDisabled !== undefined;
		const needsAuthUpdate = needsAuthMetadataUpdate || email !== undefined;

		let currentUser: Awaited<
			ReturnType<typeof adminClient.auth.admin.getUserById>
		>["data"]["user"] | null = null;
		let currentProfile: CurrentProfile | null = null;
		let supportsProfileAvatarPrecedence = false;

		if (needsAuthMetadataUpdate || !needsAuthUpdate) {
			const { data, error: currentUserError } =
				await adminClient.auth.admin.getUserById(userId);
			currentUser = data.user;

			if (currentUserError || !currentUser) {
				return NextResponse.json(
					{ error: currentUserError?.message || "User not found" },
					{ status: currentUserError ? 400 : 404 },
				);
			}
		}

		if (name !== undefined || avatar !== undefined || email !== undefined) {
			const { data: profileData, error: profileError } = await adminClient
				.from("profiles")
				.select("display_name, avatar_url, email")
				.eq("id", userId)
				.maybeSingle();

			if (profileError) {
				console.error("Error fetching current profile:", profileError);
				return NextResponse.json(
					{ error: "Failed to fetch current profile" },
					{ status: 500 },
				);
			}

			currentProfile = profileData;

			if (avatar !== undefined) {
				const {
					data: avatarProfileData,
					error: avatarProfileError,
				} = await adminClient
					.from("profiles")
					.select("manual_avatar_url, provider_avatar_url")
					.eq("id", userId)
					.maybeSingle();

				if (avatarProfileError) {
					if (!isMissingProfileAvatarColumnError(avatarProfileError)) {
						console.error(
							"Error fetching current profile avatar fields:",
							avatarProfileError,
						);
						return NextResponse.json(
							{ error: "Failed to fetch current profile" },
							{ status: 500 },
						);
					}
				} else {
					supportsProfileAvatarPrecedence = true;
					currentProfile = {
						...(currentProfile ?? {
							display_name: null,
							avatar_url: null,
							email: null,
						}),
						...(avatarProfileData ?? {}),
					};
				}
			}
		}

		// Build update payload
		const updateData: {
			user_metadata?: Record<string, any>;
			app_metadata?: Record<string, any>;
			email?: string;
			ban_duration?: string;
		} = {};

		// Update user_metadata if name is provided
		if (name !== undefined && currentUser) {
			updateData.user_metadata = {
				...currentUser.user_metadata,
			};

			if (name !== undefined) {
				// Use display_name to avoid OAuth provider overwrites
				updateData.user_metadata.display_name = name;
			}
		}

		if (role !== undefined && currentUser) {
			updateData.app_metadata = {
				...currentUser.app_metadata,
				role: role as ValidRole,
			};
		}

		if (accessDisabled !== undefined && currentUser) {
			updateData.app_metadata = {
				...currentUser.app_metadata,
				...updateData.app_metadata,
				access_disabled: accessDisabled,
				access_disabled_at: accessDisabled
					? new Date().toISOString()
					: null,
				access_disabled_by: accessDisabled ? adminUserId : null,
			};
			updateData.ban_duration = accessDisabled
				? ACCESS_BAN_DURATION
				: "none";
		}

		// Update email if provided
		if (email !== undefined) {
			updateData.email = email;
		}

		let updatedAuthUser = currentUser;

		if (needsAuthUpdate) {
			const { data, error } = await adminClient.auth.admin.updateUserById(
				userId,
				updateData,
			);

			if (error) {
				console.error("Error updating user:", error);
				return NextResponse.json(
					{ error: error.message || "Failed to update user" },
					{ status: 400 },
				);
			}

			updatedAuthUser = data.user;
		}

		if (role !== undefined || accessDisabled !== undefined) {
			const { error: missionInvalidationError } = await adminClient
				.from(MISSION_SNAPSHOT_TABLE)
				.delete()
				.neq("player_id", "00000000-0000-0000-0000-000000000000");

			if (missionInvalidationError) {
				console.error(
					"User ranking access changed, but mission snapshots could not be invalidated:",
					missionInvalidationError,
				);
				return NextResponse.json(
					{
						error:
							"User access changed, but missions could not be refreshed",
					},
					{ status: 500 },
				);
			}
		}

		if (sessionsPerWeek !== undefined) {
			const scheduleSettingsMutation =
				parsedSessionsPerWeek === null
					? adminClient
							.from("player_schedule_settings")
							.delete()
							.eq("user_id", userId)
					: adminClient.from("player_schedule_settings").upsert(
							{
								user_id: userId,
								sessions_per_week:
									parsedSessionsPerWeek as SessionsPerWeek,
							},
							{ onConflict: "user_id" },
						);

			const { error: scheduleSettingsError } =
				await scheduleSettingsMutation;

			if (scheduleSettingsError) {
				console.error(
					"Error updating player schedule settings:",
					scheduleSettingsError,
				);
				return NextResponse.json(
					{ error: "Failed to update player schedule settings" },
					{ status: 500 },
				);
			}
		}

		if (name !== undefined || avatar !== undefined || email !== undefined) {
			const providerAvatarUrl =
				currentProfile?.provider_avatar_url ||
				getProviderAvatarFromMetadata(currentUser?.user_metadata);
			const profileUpdateData: {
				id: string;
				display_name: string;
				email: string | null;
				avatar_url?: string | null;
				manual_avatar_url?: string | null;
			} = {
				id: userId,
				display_name:
					name !== undefined
						? name
						: currentProfile?.display_name ||
						  currentUser?.user_metadata?.display_name ||
						  currentUser?.user_metadata?.name ||
						  currentUser?.user_metadata?.full_name ||
						  currentUser?.email?.split("@")[0] ||
						  "User",
				email:
					email !== undefined
						? email
						: currentProfile?.email || currentUser?.email || null,
			};

			if (avatar !== undefined) {
				const nextManualAvatarUrl = avatar || null;

				if (supportsProfileAvatarPrecedence) {
					profileUpdateData.manual_avatar_url = nextManualAvatarUrl;
					profileUpdateData.avatar_url = getEffectiveAvatar(
						nextManualAvatarUrl,
						providerAvatarUrl,
					);
				} else {
					profileUpdateData.avatar_url = nextManualAvatarUrl;
				}
			}

			let { error: profileUpdateError } = await adminClient
				.from("profiles")
				.upsert(profileUpdateData, { onConflict: "id" });

			if (
				profileUpdateError &&
				isMissingProfileAvatarColumnError(profileUpdateError) &&
				"manual_avatar_url" in profileUpdateData
			) {
				const fallbackProfileUpdateData = { ...profileUpdateData };
				delete fallbackProfileUpdateData.manual_avatar_url;
				const fallbackResult = await adminClient
					.from("profiles")
					.upsert(fallbackProfileUpdateData, { onConflict: "id" });
				profileUpdateError = fallbackResult.error;
			}

			if (profileUpdateError) {
				console.error("Error updating profile:", profileUpdateError);
				return NextResponse.json(
					{ error: "Failed to update profile" },
					{ status: 500 },
				);
			}
		}

		if (
			name !== undefined ||
			avatar !== undefined ||
			role !== undefined ||
			accessDisabled !== undefined
		) {
			revalidateTag("statistics");
		}

		if (!updatedAuthUser) {
			const { data, error: userFetchError } =
				await adminClient.auth.admin.getUserById(userId);
			updatedAuthUser = data.user;

			if (userFetchError || !updatedAuthUser) {
				return NextResponse.json(
					{ error: userFetchError?.message || "User not found" },
					{ status: userFetchError ? 400 : 404 },
				);
			}
		}

		const { data: updatedProfile, error: updatedProfileError } =
			await adminClient
				.from("profiles")
				.select("display_name, avatar_url")
				.eq("id", userId)
				.maybeSingle();

		if (updatedProfileError) {
			console.error("Error fetching updated profile:", updatedProfileError);
			return NextResponse.json(
				{ error: "Failed to fetch updated profile" },
				{ status: 500 },
			);
		}

		const {
			data: scheduleSettings,
			error: scheduleSettingsFetchError,
		} = await adminClient
			.from("player_schedule_settings")
			.select("sessions_per_week")
			.eq("user_id", userId)
			.maybeSingle();

		if (scheduleSettingsFetchError) {
			console.error(
				"Error fetching updated player schedule settings:",
				scheduleSettingsFetchError,
			);
			return NextResponse.json(
				{ error: "Failed to fetch updated player schedule settings" },
				{ status: 500 },
			);
		}

		const updatedUser = {
			id: updatedAuthUser.id,
			email: updatedAuthUser.email || "",
			name:
				updatedProfile?.display_name ||
				updatedAuthUser.user_metadata?.display_name ||
				updatedAuthUser.user_metadata?.name ||
				updatedAuthUser.user_metadata?.full_name ||
				updatedAuthUser.email?.split("@")[0] ||
				"User",
			avatar:
				updatedProfile?.avatar_url ||
				getProviderAvatarFromMetadata(updatedAuthUser.user_metadata) ||
				null,
			sessionsPerWeek: parseSessionsPerWeek(
				scheduleSettings?.sessions_per_week,
			),
			role: getManagedRoleFromAuthUser(updatedAuthUser),
			accessDisabled:
				updatedAuthUser.app_metadata?.access_disabled === true,
		};

		return NextResponse.json({
			user: updatedUser,
			message: accessDisabled
				? "User platform access removed successfully."
				: email
				? "User updated. Email confirmation sent to new address."
				: "User updated successfully.",
		});
	} catch (error) {
		console.error(
			"Unexpected error in PATCH /api/admin/users/[userId]:",
			error,
		);
		return NextResponse.json(
			{ error: "Internal server error" },
			{ status: 500 },
		);
	}
}
