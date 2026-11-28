"use client";

import { useEffect, useState } from "react";
import { useParams } from "next/navigation";
import { AuthGuard } from "@/components/auth/auth-guard";
import { AppShell } from "@/components/app-shell";
import { StateBlock } from "@/components/ui/state-block";
import { PageLoading } from "@/components/ui/loading";
import { ProfileHeader, RecordStrip } from "@/components/player/profile-header";
import { PerformanceTrend } from "@/components/player/performance-trend";
import { useAuth } from "@/lib/auth/useAuth";
import { t } from "@/lib/i18n";

type TeamData = {
	id: string;
	display_name: string;
	player1: {
		id: string;
		display_name: string;
		avatar: string | null;
	};
	player2: {
		id: string;
		display_name: string;
		avatar: string | null;
	};
	matches_played: number;
	wins: number;
	losses: number;
	draws: number;
	sets_won: number;
	sets_lost: number;
	elo: number;
};

function TeamPageContent() {
	const params = useParams();
	const teamId = params.id as string;
	const { session } = useAuth();
	const accessToken = session?.access_token;
	const [teamData, setTeamData] = useState<TeamData | null>(null);
	const [loading, setLoading] = useState(true);
	const [error, setError] = useState<string | null>(null);

	useEffect(() => {
		const fetchTeamData = async () => {
			try {
				setLoading(true);
				setError(null);

				if (!accessToken) {
					setError(t.statistics.error.notAuthenticated);
					return;
				}

				const response = await fetch(`/api/team/${teamId}`, {
					headers: {
						Authorization: `Bearer ${accessToken}`,
					},
				});

				if (!response.ok) {
					if (response.status === 404) {
						setError(t.teamPage.error.notFound);
					} else {
						setError(t.teamPage.error.fetchFailed);
					}
					return;
				}

				const data = (await response.json()) as TeamData;
				setTeamData(data);
			} catch (fetchError) {
				console.error("Error fetching team data:", fetchError);
				setError(t.teamPage.error.fetchFailed);
			} finally {
				setLoading(false);
			}
		};

		if (teamId) {
			void fetchTeamData();
		}
	}, [accessToken, teamId]);

	return (
		<AppShell title={teamData?.display_name ?? t.statistics.table.team} showHeader={false} contentPadding={false} insetClassName="player-profile-native-shell" bodyClassName="player-profile-native-content">
			{loading ? (
				<PageLoading label={t.teamPage.loading} />
			) : error || !teamData ? (
				<StateBlock
					variant="error"
					size="lg"
					title={error || t.teamPage.error.notFound}
				/>
			) : (
				<main className="player-profile-native mx-auto flex w-full max-w-[848px] flex-col gap-7 px-5 pb-11">
					<ProfileHeader player={teamData.player1} partner={teamData.player2} stats={null} currentElo={teamData.elo} />
					<RecordStrip stats={teamData} />
					<dl className="flex justify-around text-center">
						<div><dt>{t.statistics.table.matches}</dt><dd className="text-2xl font-bold">{teamData.matches_played}</dd></div>
						<div><dt>{t.teamPage.stats.sets}</dt><dd className="text-2xl font-bold">{teamData.sets_won}/{teamData.sets_lost}</dd></div>
					</dl>
					<PerformanceTrend
						primaryPlayerName={teamData.display_name}
						historyUrl={`/api/team/${teamId}/elo-history`}
						primaryCacheKey={`team_elo_history_${teamId}`}
						emptyStateLabel={t.teamPage.notEnoughData}
							/>
				</main>
			)}
		</AppShell>
	);
}

export default function TeamPage() {
	return (
		<AuthGuard>
			<TeamPageContent />
		</AuthGuard>
	);
}
