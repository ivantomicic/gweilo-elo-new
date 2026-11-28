"use client";

import {
	authenticatedFetch,
	AuthSessionUnavailableError,
} from "@/lib/auth/authenticated-fetch";

import { useState, useEffect, useRef } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { useWebHaptics } from "web-haptics/react";
import { AuthGuard } from "@/components/auth/auth-guard";
import { SessionCreationGuard } from "@/components/auth/session-creation-guard";
import {
	phaseHeader,
	SchedulePhaseHeader,
} from "./_components/schedule-phase-header";
import { SessionCreationShell } from "@/components/sessions/session-creation-shell";
import { Avatar, AvatarFallback, AvatarImage } from "@/components/ui/avatar";
import { Loading } from "@/components/ui/loading";
import { RoundCard } from "./_components/round-card";
import { FirstRoundEditor } from "./_components/first-round-editor";
import { swapFirstRoundPlayers } from "@/lib/sessions/first-round";
import { supabase } from "@/lib/supabase/client";
import { createClientUuid } from "@/lib/sessions/client-uuid";
import { buildSessionCreationRequest } from "@/lib/sessions/request";
import {
	generateSchedule,
	type FourPlayerFormat,
	type SixPlayerFormat,
} from "@/lib/sessions/schedule";
import { parseSelectedPlayers } from "@/lib/sessions/selected-players";

type Player = {
	id: string;
	name: string;
	avatar: string | null;
	isPlaceholder?: boolean;
};

type Match = {
	type: "singles" | "doubles";
	players: Player[];
};

type Round = {
	id: string;
	roundNumber: number;
	matches: Match[];
	restingPlayers?: Player[];
	isDynamic?: boolean; // Flag to indicate this round will be updated dynamically
	dynamicNote?: {
		title: string;
		description: string;
	};
};

type ScheduleBuildResult = {
	shuffledPlayers: Player[];
	rounds: Round[];
	isManuallyManagingRounds: boolean;
};

type SixPlayerTeamKey = "A" | "B" | "C";

const getSixPlayerCandidateTeams = (
	players: Player[],
): Record<SixPlayerTeamKey, [string, string]> | null => {
	if (players.length !== 6) {
		return null;
	}

	return {
		A: [players[0].id, players[1].id],
		B: [players[2].id, players[3].id],
		C: [players[4].id, players[5].id],
	};
};

/**
 * Generate schedule for 2 players
 *
 * Single match between the two players
 */
const generateScheduleFor2Players = (players: Player[]): Round[] => {
	if (players.length !== 2) return [];

	const [A, B] = players;
	return [
		{
			id: "1",
			roundNumber: 1,
			matches: [{ type: "singles", players: [A, B] }],
		},
	];
};

/**
 * Generate schedule for 3 players
 *
 * Round 1: Two random players play, third rests (not shown)
 * Round 2: Player who rested in Round 1 vs Winner of Round 1
 * Round 3: Remaining pairing (Loser of Round 2 vs player who didn't play Round 2)
 *
 * Since match results aren't known yet at schedule generation time,
 * we generate an initial deterministic schedule showing all pairings.
 * The dynamic part (winner-based matchups) will be handled when results are entered.
 */
const generateScheduleFor3Players = (players: Player[]): Round[] => {
	if (players.length !== 3) return [];

	const [A, B, C] = players;
	const rounds: Round[] = [];

	// Round 1: Two players play (A vs B), C rests (not shown in UI)
	rounds.push({
		id: "1",
		roundNumber: 1,
		matches: [{ type: "singles", players: [A, B] }],
	});

	// Round 2: Player who rested (C) vs one of the Round 1 players
	// Since we don't know the winner yet, show C vs A (will be updated when Round 1 result is known)
	rounds.push({
		id: "2",
		roundNumber: 2,
		matches: [{ type: "singles", players: [C, A] }],
	});

	// Round 3: Remaining pairing (B vs C)
	// This ensures all pairings (AB, AC, BC) are covered
	rounds.push({
		id: "3",
		roundNumber: 3,
		matches: [{ type: "singles", players: [B, C] }],
	});

	return rounds;
};

/**
 * Generate schedule for 4 players
 *
 * Rounds 1-3: Singles (each player plays every other player once)
 * - 2 matches per round
 *
 * Rounds 4-6: Doubles (each player pairs with everyone once)
 * - 1 match per round
 */
const generateScheduleFor4Players = (
	players: Player[],
	format: FourPlayerFormat = "mixed",
): Round[] => {
	if (players.length !== 4) return [];

	const [A, B, C, D] = players;
	const rounds: Round[] = [];

	// Singles rounds (1-3): Each player plays every other player once
	// Round 1: A vs B, C vs D
	rounds.push({
		id: "1",
		roundNumber: 1,
		matches: [
			{ type: "singles", players: [A, B] },
			{ type: "singles", players: [C, D] },
		],
	});

	// Round 2: A vs C, B vs D
	rounds.push({
		id: "2",
		roundNumber: 2,
		matches: [
			{ type: "singles", players: [A, C] },
			{ type: "singles", players: [B, D] },
		],
	});

	// Round 3: A vs D, B vs C
	rounds.push({
		id: "3",
		roundNumber: 3,
		matches: [
			{ type: "singles", players: [A, D] },
			{ type: "singles", players: [B, C] },
		],
	});

	if (format === "singles") {
		return rounds;
	}

	// Doubles rounds (4-6): Each player pairs with everyone once
	// Round 4: (A + B) vs (C + D)
	rounds.push({
		id: "4",
		roundNumber: 4,
		matches: [{ type: "doubles", players: [A, B, C, D] }],
	});

	// Round 5: (A + C) vs (B + D)
	rounds.push({
		id: "5",
		roundNumber: 5,
		matches: [{ type: "doubles", players: [A, C, B, D] }],
	});

	// Round 6: (A + D) vs (B + C)
	rounds.push({
		id: "6",
		roundNumber: 6,
		matches: [{ type: "doubles", players: [A, D, B, C] }],
	});

	return rounds;
};

/**
 * Generate schedule for 5 players
 *
 * Total rounds: 10
 * Each round: 2 singles matches (4 players play, 1 rests - not shown)
 * The first 5-round rotation is repeated for the second hour
 * Every player rests exactly twice
 * Every player plays 8 matches total
 * Every pairing happens twice across the full session
 */
const generateScheduleFor5Players = (players: Player[]): Round[] => {
	if (players.length !== 5) return [];

	const [A, B, C, D, E] = players;
	const firstRotation: Round[] = [];

	// Round 1: A rests → BC, DE
	firstRotation.push({
		id: "1",
		roundNumber: 1,
		matches: [
			{ type: "singles", players: [B, C] },
			{ type: "singles", players: [D, E] },
		],
	});

	// Round 2: B rests → AD, CE (using A, C, D, E)
	firstRotation.push({
		id: "2",
		roundNumber: 2,
		matches: [
			{ type: "singles", players: [A, D] },
			{ type: "singles", players: [C, E] },
		],
	});

	// Round 3: C rests → AE, BD (using A, B, D, E)
	firstRotation.push({
		id: "3",
		roundNumber: 3,
		matches: [
			{ type: "singles", players: [A, E] },
			{ type: "singles", players: [B, D] },
		],
	});

	// Round 4: D rests → AC, BE (using A, B, C, E)
	firstRotation.push({
		id: "4",
		roundNumber: 4,
		matches: [
			{ type: "singles", players: [A, C] },
			{ type: "singles", players: [B, E] },
		],
	});

	// Round 5: E rests → AB, CD (using A, B, C, D)
	firstRotation.push({
		id: "5",
		roundNumber: 5,
		matches: [
			{ type: "singles", players: [A, B] },
			{ type: "singles", players: [C, D] },
		],
	});

	const secondRotation = firstRotation.map((round) => ({
		...round,
		id: String(round.roundNumber + 5),
		roundNumber: round.roundNumber + 5,
		matches: round.matches.map((match) => ({
			...match,
			players: [...match.players],
		})),
	}));

	return [...firstRotation, ...secondRotation];
};

/**
 * Generate schedule for 6 players
 *
 * Players are organized into 3 doubles teams based on selection order:
 * Team A: players[0], players[1]
 * Team B: players[2], players[3]
 * Team C: players[4], players[5]
 *
 * Phase 1 - Singles (Rounds 1-4):
 * - 4 rounds, 3 singles matches each
 * - Each player plays 4 matches (against all players except their doubles partner)
 * - No duplicate matchups
 *
 * Phase 2 - Mixed (Rounds 5-7):
 * - 3 rounds, each with 1 doubles match + 1 singles match
 * - Each doubles team plays exactly one doubles match
 * - Each doubles team plays exactly one internal singles match (A vs B within team)
 * - All players play every round
 */
const generateScheduleFor6Players = (
	players: Player[],
	round5SinglesTeam: SixPlayerTeamKey = "C",
): Round[] => {
	if (players.length !== 6) return [];

	// Organize players into teams (based on selection order from Step 2):
	// Team A: players[0], players[1]
	// Team B: players[2], players[3]
	// Team C: players[4], players[5]
	const [A, B, C, D, E, F] = players;
	const teams: Record<SixPlayerTeamKey, [Player, Player]> = {
		A: [A, B],
		B: [C, D],
		C: [E, F],
	};
	const round5SinglesPlayers = teams[round5SinglesTeam];
	const doublesTeamKeys = (["A", "B", "C"] as SixPlayerTeamKey[]).filter(
		(teamKey) => teamKey !== round5SinglesTeam,
	);
	const round5DoublesTeam1Key = doublesTeamKeys[0];
	const round5DoublesTeam2Key = doublesTeamKeys[1];
	const round5DoublesTeam1Players = teams[round5DoublesTeam1Key];
	const round5DoublesTeam2Players = teams[round5DoublesTeam2Key];

	const rounds: Round[] = [];

	// Phase 1: Singles rounds (1-4)
	// Each round has 3 matches, ensuring no player plays their doubles partner
	// All 12 valid cross-team pairings are used exactly once

	// Round 1: A vs C, B vs E, D vs F
	rounds.push({
		id: "1",
		roundNumber: 1,
		matches: [
			{ type: "singles", players: [A, C] },
			{ type: "singles", players: [B, E] },
			{ type: "singles", players: [D, F] },
		],
	});

	// Round 2: A vs D, B vs F, C vs E
	rounds.push({
		id: "2",
		roundNumber: 2,
		matches: [
			{ type: "singles", players: [A, D] },
			{ type: "singles", players: [B, F] },
			{ type: "singles", players: [C, E] },
		],
	});

	// Round 3: A vs E, B vs D, C vs F
	rounds.push({
		id: "3",
		roundNumber: 3,
		matches: [
			{ type: "singles", players: [A, E] },
			{ type: "singles", players: [B, D] },
			{ type: "singles", players: [C, F] },
		],
	});

	// Round 4: A vs F, B vs C, D vs E
	// All 12 valid cross-team pairings are now used exactly once
	rounds.push({
		id: "4",
		roundNumber: 4,
		matches: [
			{ type: "singles", players: [A, F] },
			{ type: "singles", players: [B, C] },
			{ type: "singles", players: [D, E] },
		],
	});

	// Phase 2: Mixed rounds (5-7)
	// Each round: 1 doubles match + 1 singles match (internal to the remaining team)
	// Each doubles team plays exactly one doubles match and one internal singles match

	// Round 5: two teams play doubles, remaining team plays internal singles
	rounds.push({
		id: "5",
		roundNumber: 5,
		matches: [
			{
				type: "doubles",
				players: [
					...round5DoublesTeam1Players,
					...round5DoublesTeam2Players,
				],
			},
			{ type: "singles", players: [...round5SinglesPlayers] },
		],
	});

	// Round 6: Dynamically determined after Round 5
	// Winners from Round 5 doubles + players from Round 5 singles
	// For now, we'll use a placeholder that will be updated after Round 5 is completed
	rounds.push({
		id: "6",
		roundNumber: 6,
		matches: [
			{
				type: "doubles",
				players: [
					...round5DoublesTeam1Players,
					...round5SinglesPlayers,
				],
			},
			{ type: "singles", players: [...round5DoublesTeam2Players] },
		],
		isDynamic: true, // Flag to indicate this round will be updated dynamically
	});

	// Round 7: Dynamically determined after Round 5
	// Doubles losers vs Round 5 singles, doubles winners play singles
	rounds.push({
		id: "7",
		roundNumber: 7,
		matches: [
			{
				type: "doubles",
				players: [
					...round5DoublesTeam2Players,
					...round5SinglesPlayers,
				],
			},
			{ type: "singles", players: [...round5DoublesTeam1Players] },
		],
		isDynamic: true,
		dynamicNote: {
			title: "Schedule will be determined after Round 5 is completed.",
			description:
				"Round 5 doubles winners will play singles, and doubles losers will play doubles against Round 5 singles.",
		},
	});

	return rounds;
};

const getSinglesMatchups = (rounds: Round[]): Set<string> => {
	const matchups = new Set<string>();

	rounds.forEach((round) => {
		round.matches.forEach((match) => {
			if (match.type === "singles" && match.players.length === 2) {
				const [p1, p2] = match.players.map((player) => player.id).sort();
				matchups.add(`${p1}-${p2}`);
			}
		});
	});

	return matchups;
};

const shufflePlayers = (players: Player[]): Player[] =>
	[...players].sort(() => Math.random() - 0.5);

const buildRandomizedSchedule = (
	selectedPlayers: Player[],
	playerCount: number,
	originalSchedule: Round[],
	fourPlayerFormat: FourPlayerFormat,
	sixPlayerFormat: SixPlayerFormat,
	sixPlayerRound5SinglesTeam: SixPlayerTeamKey,
): ScheduleBuildResult => {
	if (playerCount === 2) {
		return {
			shuffledPlayers: selectedPlayers,
			rounds: originalSchedule,
			isManuallyManagingRounds: false,
		};
	}

	if (
		(playerCount === 4 && fourPlayerFormat === "singles") ||
		(playerCount === 6 && sixPlayerFormat === "singles")
	) {
		const shuffledPlayers = shufflePlayers(selectedPlayers);
		return {
			shuffledPlayers,
			rounds: generateSchedule(shuffledPlayers, {
				fourPlayerFormat,
				sixPlayerFormat,
				sixPlayerRound5SinglesTeam,
			}),
			isManuallyManagingRounds: true,
		};
	}

	let doublesRoundsToPreserve: Round[] = [];
	let mixedRoundsToPreserve: Round[] = [];

	if (playerCount === 4) {
		doublesRoundsToPreserve = originalSchedule.filter(
			(round) => round.roundNumber >= 4 && round.roundNumber <= 6,
		);
	} else if (playerCount === 6) {
		mixedRoundsToPreserve = originalSchedule.filter(
			(round) => round.roundNumber >= 5 && round.roundNumber <= 7,
		);
	}

	const preservedSinglesMatchups =
		playerCount === 6
			? getSinglesMatchups(mixedRoundsToPreserve)
			: new Set<string>();

	let attempts = 0;
	const maxAttempts = 10;
	let finalRounds: Round[] = [];
	let finalShuffledPlayers = selectedPlayers;
	const shuffleOpeningPlayers = () =>
		playerCount === 6
			? [0, 1, 2].sort(() => Math.random() - 0.5).flatMap((team) => {
					const pair = selectedPlayers.slice(team * 2, team * 2 + 2);
					return Math.random() < 0.5 ? pair : pair.reverse();
				})
			: shufflePlayers(selectedPlayers);

	while (attempts < maxAttempts) {
		const shuffled = shuffleOpeningPlayers();
		const newRounds = generateSchedule(shuffled);

		if (playerCount === 6) {
			const newSinglesRounds = newRounds.filter(
				(round) => round.roundNumber >= 1 && round.roundNumber <= 4,
			);
			const newSinglesMatchups = getSinglesMatchups(newSinglesRounds);
			let hasConflict = false;

			for (const matchup of newSinglesMatchups) {
				if (preservedSinglesMatchups.has(matchup)) {
					hasConflict = true;
					break;
				}
			}

			if (hasConflict) {
				attempts++;
				continue;
			}

			finalRounds = [...newSinglesRounds, ...mixedRoundsToPreserve];
			finalShuffledPlayers = shuffled;
			break;
		}

		if (playerCount === 4) {
			const newSinglesRounds = newRounds.filter(
				(round) => round.roundNumber >= 1 && round.roundNumber <= 3,
			);
			finalRounds = [...newSinglesRounds, ...doublesRoundsToPreserve];
			finalShuffledPlayers = shuffled;
			break;
		}

		finalRounds = newRounds;
		finalShuffledPlayers = shuffled;
		break;
	}

	if (finalRounds.length === 0) {
		const shuffled = shuffleOpeningPlayers();
		const newRounds = generateSchedule(shuffled);

		if (playerCount === 4) {
			const newSinglesRounds = newRounds.filter(
				(round) => round.roundNumber >= 1 && round.roundNumber <= 3,
			);
			finalRounds = [...newSinglesRounds, ...doublesRoundsToPreserve];
		} else if (playerCount === 6) {
			const newSinglesRounds = newRounds.filter(
				(round) => round.roundNumber >= 1 && round.roundNumber <= 4,
			);
			finalRounds = [...newSinglesRounds, ...mixedRoundsToPreserve];
		} else {
			finalRounds = newRounds;
		}

		finalShuffledPlayers = shuffled;
	}

	return {
		shuffledPlayers: playerCount === 6 ? selectedPlayers : finalShuffledPlayers,
		rounds: finalRounds,
		isManuallyManagingRounds: playerCount === 4 || playerCount === 6,
	};
};

function SchedulePageContent() {
	const router = useRouter();
	const searchParams = useSearchParams();
	const { trigger } = useWebHaptics();
	const playerCount = parseInt(searchParams.get("count") || "0", 10);
	const fourPlayerFormat: FourPlayerFormat =
		searchParams.get("format") === "singles" ? "singles" : "mixed";
	const sixPlayerFormat: SixPlayerFormat =
		searchParams.get("format") === "singles" ? "singles" : "mixed";
	const playersHref = `/start-session/players?count=${playerCount}${
		playerCount === 4
			? `&format=${fourPlayerFormat}`
			: playerCount === 6
				? `&format=${sixPlayerFormat}`
				: ""
	}`;

	// Get selected players from sessionStorage
	const [selectedPlayers, setSelectedPlayers] = useState<Player[]>(() => {
		if (typeof window === "undefined") return [];
		return parseSelectedPlayers(sessionStorage.getItem("selectedPlayers"));
	});

	const creationKey = useRef(createClientUuid());
	const [sixPlayerRound5SinglesTeam, setSixPlayerRound5SinglesTeam] =
		useState<SixPlayerTeamKey>("C");
	const [isLoadingSixPlayerRound5Team, setIsLoadingSixPlayerRound5Team] =
		useState(playerCount === 6 && sixPlayerFormat === "mixed");

	const selectedPlayerIdsKey = selectedPlayers.map((player) => player.id).join(",");
	const scheduleSeedKey = `${selectedPlayerIdsKey}:${fourPlayerFormat}:${sixPlayerFormat}:${sixPlayerRound5SinglesTeam}`;
	const initialScheduleState =
		selectedPlayers.length === playerCount &&
		(playerCount !== 6 ||
			sixPlayerFormat === "singles" ||
			!isLoadingSixPlayerRound5Team)
			? (() => {
					const baseSchedule = generateSchedule(selectedPlayers, {
						fourPlayerFormat,
						sixPlayerFormat,
						sixPlayerRound5SinglesTeam,
					});
					return {
						originalSchedule: baseSchedule,
						...buildRandomizedSchedule(
							selectedPlayers,
							playerCount,
							baseSchedule,
							fourPlayerFormat,
							sixPlayerFormat,
							sixPlayerRound5SinglesTeam,
						),
					};
				})()
			: {
					originalSchedule: [] as Round[],
					shuffledPlayers: [] as Player[],
					rounds: [] as Round[],
					isManuallyManagingRounds: false,
				};

	// State for shuffled players (for randomize functionality)
	const [shuffledPlayers, setShuffledPlayers] =
		useState<Player[]>(initialScheduleState.shuffledPlayers);

	// Store original schedule (before randomization) to preserve doubles rounds
	const [originalSchedule, setOriginalSchedule] = useState<Round[]>(
		initialScheduleState.originalSchedule,
	);

	// Track if we're manually managing rounds (to prevent useEffect from overwriting)
	const [isManuallyManagingRounds, setIsManuallyManagingRounds] = useState(
		initialScheduleState.isManuallyManagingRounds,
	);
	const [initializedScheduleSeedKey, setInitializedScheduleSeedKey] = useState(
		initialScheduleState.rounds.length > 0 ? scheduleSeedKey : "",
	);

	useEffect(() => {
		if (
			playerCount !== 6 ||
			sixPlayerFormat === "singles" ||
			selectedPlayers.length !== playerCount
		) {
			setIsLoadingSixPlayerRound5Team(false);
			return;
		}

		let cancelled = false;

		const loadPreferredRound5Team = async () => {
			try {
				setIsLoadingSixPlayerRound5Team(true);

				const {
					data: { session },
				} = await supabase.auth.getSession();

				if (!session) {
					return;
				}

				const candidateTeams = getSixPlayerCandidateTeams(selectedPlayers);
				if (!candidateTeams) {
					return;
				}

				const response = await authenticatedFetch("/api/sessions/6-player-round5-team", {
					method: "POST",
					headers: {
						"Content-Type": "application/json",
						Authorization: `Bearer ${session.access_token}`,
					},
					body: JSON.stringify({ candidateTeams }),
				});

				if (!response.ok) {
					const errorData = await response.json().catch(() => null);
					console.error(
						"Failed to fetch preferred 6-player round 5 team:",
						errorData?.error || response.statusText,
					);
					return;
				}

				const data = (await response.json()) as {
					preferredSinglesTeam?: SixPlayerTeamKey;
				};

				if (
					!cancelled &&
					(data.preferredSinglesTeam === "A" ||
						data.preferredSinglesTeam === "B" ||
						data.preferredSinglesTeam === "C")
				) {
					setSixPlayerRound5SinglesTeam(data.preferredSinglesTeam);
				}
			} catch (error) {
				console.error(
					"Error fetching preferred 6-player round 5 team:",
					error,
				);
			} finally {
				if (!cancelled) {
					setIsLoadingSixPlayerRound5Team(false);
				}
			}
		};

		void loadPreferredRound5Team();

		return () => {
			cancelled = true;
		};
	}, [playerCount, selectedPlayers, sixPlayerFormat]);

	// Update shuffled players and original schedule when selected players change
	useEffect(() => {
		if (
			selectedPlayers.length === playerCount &&
			(playerCount !== 6 ||
				sixPlayerFormat === "singles" ||
				!isLoadingSixPlayerRound5Team) &&
			scheduleSeedKey !== initializedScheduleSeedKey
		) {
			const baseSchedule = generateSchedule(selectedPlayers, {
				fourPlayerFormat,
				sixPlayerFormat,
				sixPlayerRound5SinglesTeam,
			});
			const randomizedSchedule = buildRandomizedSchedule(
				selectedPlayers,
				playerCount,
				baseSchedule,
				fourPlayerFormat,
				sixPlayerFormat,
				sixPlayerRound5SinglesTeam,
			);

			setInitializedScheduleSeedKey(scheduleSeedKey);
			setOriginalSchedule(baseSchedule);
			setShuffledPlayers(randomizedSchedule.shuffledPlayers);
			setRounds(randomizedSchedule.rounds);
			setIsManuallyManagingRounds(
				randomizedSchedule.isManuallyManagingRounds,
			);
		}
	}, [
		selectedPlayers,
		playerCount,
		scheduleSeedKey,
		initializedScheduleSeedKey,
		isLoadingSixPlayerRound5Team,
		fourPlayerFormat,
		sixPlayerFormat,
		sixPlayerRound5SinglesTeam,
	]);

	// Generate schedule from shuffled players
	const [rounds, setRounds] = useState<Round[]>(initialScheduleState.rounds);

	// Update schedule when shuffled players change (only if not manually managing)
	useEffect(() => {
		if (shuffledPlayers.length === playerCount && !isManuallyManagingRounds) {
			const newRounds = generateSchedule(shuffledPlayers);
			setRounds(newRounds);
		}
	}, [shuffledPlayers, playerCount, isManuallyManagingRounds]);

	// Redirect if invalid playerCount or no players
	useEffect(() => {
		if (!playerCount || playerCount < 2 || playerCount > 6) {
			router.push("/start-session");
			return;
		}
		if (selectedPlayers.length !== playerCount) {
			router.push(
				`/start-session/players?count=${playerCount}${
					playerCount === 4
						? `&format=${fourPlayerFormat}`
						: playerCount === 6
							? `&format=${sixPlayerFormat}`
							: ""
				}`,
			);
			return;
		}
	}, [
		fourPlayerFormat,
		sixPlayerFormat,
		playerCount,
		selectedPlayers.length,
		router,
	]);

	const [isShuffling, setIsShuffling] = useState(false);
	const [scheduleKey, setScheduleKey] = useState(0);
	const [isEditingFirstRound, setIsEditingFirstRound] = useState(false);
	const [scheduleError, setScheduleError] = useState<string | null>(null);
	const [isStartingSession, setIsStartingSession] = useState(false);

	const handleRandomize = () => {
		if (isEditingFirstRound || isStartingSession || isShuffling) return;
		setScheduleError(null);
		void trigger();
		setIsShuffling(true);
		const randomizedSchedule = buildRandomizedSchedule(
			selectedPlayers,
			playerCount,
			originalSchedule,
			fourPlayerFormat,
			sixPlayerFormat,
			sixPlayerRound5SinglesTeam,
		);
		setShuffledPlayers(randomizedSchedule.shuffledPlayers);
		setRounds(randomizedSchedule.rounds);
		setIsManuallyManagingRounds(
			randomizedSchedule.isManuallyManagingRounds,
		);
		
		setScheduleKey((previous) => previous + 1);
		window.setTimeout(() => setIsShuffling(false), 240);
	};

	const handleSwapFirstRound = (sourceId: string, targetId: string) => {
		if (isStartingSession || isShuffling) return;
		try {
			const updated = swapFirstRoundPlayers(
				rounds, selectedPlayers, sourceId, targetId,
			);
			setIsManuallyManagingRounds(true);
			setRounds(updated);
			setScheduleError(null);
			void trigger();
		} catch (error) {
			setScheduleError(
				error instanceof Error ? error.message : "Ova zamena nije moguća.",
			);
		}
	};

	const handleStartSession = async () => {
		if (isStartingSession || isEditingFirstRound || isShuffling) return;
		void trigger();

		try {
			setIsStartingSession(true);
			setScheduleError(null);

			// Call API to create session
			const response = await authenticatedFetch("/api/sessions", {
				method: "POST",
				headers: {
					"Content-Type": "application/json",
					"Idempotency-Key": creationKey.current,
				},
				body: JSON.stringify(buildSessionCreationRequest({
					playerCount,
					players: shuffledPlayers,
					rounds: rounds,
					fourPlayerFormat,
					sixPlayerFormat,
				})),
			});

			if (!response.ok) {
				const data = await response.json().catch(() => null);
				if (response.status === 409 && data?.activeSessionId) {
					router.replace(`/session/${data.activeSessionId}`);
					return;
				}
				setScheduleError(
					typeof data?.error === "string"
						? data.error
						: "Nije moguće pokrenuti termin. Pokušaj ponovo.",
				);
				return;
			}

			const data = await response.json();

			// Redirect to session page
			router.push(`/session/${data.sessionId}`);
		} catch (error) {
			console.error("Error starting session:", error);
			setScheduleError(
				error instanceof AuthSessionUnavailableError
					? "Prijava je istekla. Prijavi se ponovo da pokreneš termin."
					: "Nije moguće pokrenuti termin. Proveri vezu i pokušaj ponovo.",
			);
		} finally {
			setIsStartingSession(false);
		}
	};

	if (
		!playerCount ||
		playerCount < 2 ||
		playerCount > 6
	) {
		return null;
	}

	if (
		(playerCount === 6 &&
			sixPlayerFormat === "mixed" &&
			isLoadingSixPlayerRound5Team) ||
		rounds.length === 0
	) {
		return (
			<SessionCreationShell
				appearance="native"
				title="Raspored"
				leadingAction={{
					label: "Nazad",
					icon: "solar:alt-arrow-left-linear",
					onClick: () => router.push(playersHref),
				}}
				footerLabel="Pokreni termin"
				onFooterAction={() => {}}
				footerDisabled
			>
				<Loading label="Pravim raspored…" className="min-h-[50vh]" />
			</SessionCreationShell>
		);
	}

	return (
		<SessionCreationShell
			appearance="native"
			title="Raspored"
			leadingAction={{
				label: "Nazad",
				icon: "solar:alt-arrow-left-linear",
				disabled: isEditingFirstRound || isStartingSession,
				onClick: () => {
					void trigger();
					router.push(playersHref);
				},
			}}
			trailingAction={{
				label:
					playerCount === 6 && sixPlayerFormat === "mixed"
						? "Promeni singl raspored"
						: "Promeni raspored",
				icon: "solar:shuffle-linear",
				iconClassName:
					"transition-transform duration-200 ease-ds-out motion-reduce:transition-none " +
					(isShuffling ? "rotate-180" : "rotate-0"),
				onClick: handleRandomize,
				disabled: isShuffling || isEditingFirstRound || isStartingSession,
			}}
			footerLabel="Pokreni termin"
			onFooterAction={handleStartSession}
			footerDisabled={isStartingSession || isEditingFirstRound || isShuffling}
			footerLoading={isStartingSession}
			footerLoadingLabel="Kreiram termin…"
			contentClassName={isEditingFirstRound ? "overflow-y-hidden" : undefined}
		>
			<div className="space-y-6">
				{scheduleError && (
					<p role="alert" className="text-center text-ios-caption text-[rgb(var(--ds-native-amber))]">
						{scheduleError}
					</p>
				)}
				{playerCount === 6 && sixPlayerFormat === "mixed" && (
					<ScheduleTeamReview players={selectedPlayers} />
				)}

				<div className="space-y-6">
					{rounds.map((round) => {
						const phase = phaseHeader(
							playerCount,
							playerCount === 4 ? fourPlayerFormat : sixPlayerFormat,
							round.roundNumber,
						);

						return (
							<div
								key={round.id}
								className={
									isEditingFirstRound && round.roundNumber !== 1
										? "pointer-events-none opacity-30 transition-opacity duration-150"
										: "transition-opacity duration-150"
								}
								inert={isEditingFirstRound && round.roundNumber !== 1}
								aria-hidden={isEditingFirstRound && round.roundNumber !== 1 ? true : undefined}
							>
								{phase && <SchedulePhaseHeader {...phase} />}
								{round.roundNumber === 1 ? (
									<FirstRoundEditor
										round={round}
										players={selectedPlayers}
										forbiddenPairs={
											playerCount === 6 && sixPlayerFormat === "mixed"
												? [0, 2, 4].map((index) =>
														selectedPlayers.slice(index, index + 2).map((player) => player.id),
													)
												: []
										}
										disabled={isStartingSession || isShuffling}
										onSwap={handleSwapFirstRound}
										onDraggingChange={setIsEditingFirstRound}
									/>
								) : (
									<RoundCard
										roundNumber={round.roundNumber}
										matches={round.matches}
										restingPlayers={round.restingPlayers}
										isDynamic={round.isDynamic}
										dynamicNote={round.dynamicNote}
										shuffleKey={scheduleKey}
									/>
								)}
							</div>
						);
					})}
				</div>
			</div>
		</SessionCreationShell>
	);
}

function ScheduleTeamReview({ players }: { players: Player[] }) {
	const teams = [players.slice(0, 2), players.slice(2, 4), players.slice(4, 6)];
	const colors = [
		"text-[rgb(var(--ds-native-lime))]",
		"text-[rgb(var(--ds-native-cyan))]",
		"text-ds-button-accent-bright",
	];

	return (
		<section aria-labelledby="review-teams-heading" className="space-y-3">
			<h2
				id="review-teams-heading"
				className="text-center text-ios-caption2 font-black tracking-[0.12em] text-[rgb(var(--ds-native-muted))]"
			>
				DUBL PAROVI
			</h2>
			<div className="grid grid-cols-3 divide-x divide-ds-button-hairline/[0.13]">
				{teams.map((team, index) => (
					<div key={index} className="min-w-0 px-2 text-center">
						<div className="mx-auto flex w-fit -space-x-2">
							{team.map((player) => (
								<Avatar
									key={player.id}
									className="size-[30px] border-2 border-[rgb(var(--ds-native-background))]"
								>
									<AvatarImage
										src={player.avatar ?? undefined}
										fallbackSeed={player.name}
										alt=""
									/>
									<AvatarFallback className="bg-ds-surface-raised text-ios-label-10 font-semibold">
										{player.name.charAt(0).toUpperCase()}
									</AvatarFallback>
								</Avatar>
							))}
						</div>
						<p className="mt-1.5 truncate text-ios-caption2 font-semibold">
							<span className={`mr-1 font-black ${colors[index]}`}>
								{String.fromCharCode(65 + index)}
							</span>
							{team.map((player) => player.name).join(" i ")}
						</p>
					</div>
				))}
			</div>
		</section>
	);
}

export default function SchedulePage() {
	return (
		<AuthGuard>
			<SessionCreationGuard>
				<SchedulePageContent />
			</SessionCreationGuard>
		</AuthGuard>
	);
}
