"use client";

import { useState } from "react";
import { useRouter, useSearchParams } from "next/navigation";
import { SessionCreationShell } from "@/components/sessions/session-creation-shell";
import { generateSchedule, type SessionPlayer } from "@/lib/sessions/schedule";
import { swapFirstRoundPlayers } from "@/lib/sessions/first-round";
import { FirstRoundEditor } from "../_components/first-round-editor";
import { RoundCard } from "../_components/round-card";
import {
	phaseHeader,
	SchedulePhaseHeader,
} from "../_components/schedule-phase-header";

const roster: SessionPlayer[] = [
	"Ivan",
	"Gara",
	"Leo",
	"Miladin",
	"Andrej",
	"Marie",
].map((name, index) => ({
	id: `00000000-0000-4000-8000-${String(index + 1).padStart(12, "0")}`,
	name,
	avatar: null,
}));

function makePreview(mode: string, shuffle = false) {
	const [count, format] = mode.split("-");
	let players = roster.slice(0, Number(count));
	if (shuffle) {
		// Keep the selected doubles teams together, as the real schedule does.
		const groupSize = mode === "6-mixed" ? 2 : 1;
		const groups = Array.from(
			{ length: players.length / groupSize },
			(_, index) => players.slice(index * groupSize, (index + 1) * groupSize),
		);
		for (let index = groups.length - 1; index > 0; index--) {
			const target = Math.floor(Math.random() * (index + 1));
			[groups[index], groups[target]] = [groups[target], groups[index]];
		}
		players = groups.flat();
	}
	const rounds = generateSchedule(players, {
		fourPlayerFormat: format === "singles" ? "singles" : "mixed",
		sixPlayerFormat: format === "singles" ? "singles" : "mixed",
	});
	return { mode, players, rounds };
}

/** Local-only fixture: exercise the real editor without signing in or creating a session. */
export function SchedulePreview() {
	const router = useRouter();
	const showControls = useSearchParams().get("controls") === "1";
	const [preview, setPreview] = useState(() => makePreview("4-mixed"));
	const [dragging, setDragging] = useState(false);
	const [error, setError] = useState<string | null>(null);
	const [reducedMotion, setReducedMotion] = useState(false);
	const forbiddenPairs =
		preview.mode === "6-mixed"
			? [
					[roster[0].id, roster[1].id],
					[roster[2].id, roster[3].id],
					[roster[4].id, roster[5].id],
				]
			: [];

	return (
		<SessionCreationShell
			appearance="native"
			title="Raspored"
			leadingAction={{
				label: "Nazad",
				icon: "solar:alt-arrow-left-linear",
				onClick: () => router.push("/start-session"),
				disabled: dragging,
			}}
			trailingAction={{
				label: "Promeni raspored",
				icon: "solar:shuffle-linear",
				onClick: () => {
					setPreview(makePreview(preview.mode, true));
					setError(null);
				},
				disabled: dragging,
			}}
			footerLabel="Pokreni termin"
			onFooterAction={() =>
				setError("Ovo je lokalni pregled. Termin nije sačuvan.")
			}
			footerDisabled={dragging}
			contentClassName={dragging ? "overflow-y-hidden" : undefined}
		>
			{showControls && (
				<>
					<label className="mb-4 flex items-center justify-between gap-3 text-ios-caption">
						Format
						<select
							aria-label="Format"
							disabled={dragging}
							value={preview.mode}
							className="min-h-11 rounded-lg bg-ds-surface-raised px-3"
							onChange={(event) => {
								setPreview(makePreview(event.target.value));
								setError(null);
							}}
						>
							<option value="3-singles">3 igrača</option>
							<option value="4-mixed">4 igrača · mešovito</option>
							<option value="4-singles">4 igrača · singl</option>
							<option value="5-singles">5 igrača</option>
							<option value="6-mixed">6 igrača · mešovito</option>
							<option value="6-singles">6 igrača · singl</option>
						</select>
					</label>
					<label className="mb-3 flex min-h-11 items-center gap-2 text-ios-caption">
						<input
							type="checkbox"
							checked={reducedMotion}
							disabled={dragging}
							onChange={(event) => setReducedMotion(event.target.checked)}
						/>
						Smanjeno kretanje
					</label>
				</>
			)}
			{error && (
				<p
					role="alert"
					className="mb-3 text-ios-caption text-[rgb(var(--ds-native-amber))]"
				>
					{error}
				</p>
			)}
			<div className="space-y-6">
				{preview.rounds.map((round) => {
					const phase = phaseHeader(
						preview.players.length,
						preview.mode.endsWith("singles") ? "singles" : "mixed",
						round.roundNumber,
					);
					return (
						<div
							key={`${preview.mode}-${round.id}`}
							className="transition-opacity duration-150"
							style={{ opacity: dragging && round.roundNumber !== 1 ? 0.3 : 1 }}
							inert={dragging && round.roundNumber !== 1}
						>
							{phase && <SchedulePhaseHeader {...phase} />}
							{round.roundNumber === 1 ? (
								<FirstRoundEditor
									key={`${preview.mode}-${round.id}`}
									round={round}
									players={preview.players}
									forbiddenPairs={forbiddenPairs}
									reducedMotion={reducedMotion ? true : undefined}
									onDraggingChange={setDragging}
									onSwap={(source, target) => {
										try {
											const rounds = swapFirstRoundPlayers(
												preview.rounds,
												preview.players,
												source,
												target,
											);
											setPreview({ ...preview, rounds });
											setError(null);
										} catch (error) {
											setError(
												error instanceof Error
													? error.message
													: "Zamena nije moguća.",
											);
										}
									}}
								/>
							) : (
								<RoundCard
									roundNumber={round.roundNumber}
									matches={round.matches}
									isDynamic={round.isDynamic}
									dynamicNote={round.dynamicNote}
								/>
							)}
						</div>
					);
				})}
			</div>
		</SessionCreationShell>
	);
}
