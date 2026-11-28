"use client";

import Image from "next/image";
import { Avatar, AvatarImage, AvatarFallback } from "@/components/ui/avatar";
import { AnimatedNumber } from "@/components/ui/animated-number";
import { cn } from "@/lib/utils";
import { getRecentSessionForm } from "@/lib/statistics/recent-form";

export type PlayerProfileStats = {
	player_id: string;
	display_name: string;
	avatar: string | null;
	matches_played: number;
	wins: number;
	losses: number;
	draws: number;
	elo: number;
	recent_form: number[];
	recent_form_scores?: number[];
};

export type Outcome = "win" | "draw" | "loss";
export const tone = {
	bone: "rgb(var(--ds-native-bone))",
	muted: "rgb(var(--ds-native-muted))",
	purple: "rgb(var(--ds-native-purple-bright))",
	lime: "rgb(var(--ds-native-lime))",
	coral: "rgb(var(--ds-native-coral))",
	amber: "rgb(var(--ds-native-amber))",
};

export const outcomeAssets: Record<Outcome, string> = {
	win: "/player-profile/match-result-win.png",
	draw: "/player-profile/match-result-draw.png",
	loss: "/player-profile/match-result-loss.png",
};

const outcomeLabels: Record<Outcome, string> = {
	win: "Pobede",
	draw: "Nerešeno",
	loss: "Porazi",
};

function initials(name: string) {
	return name
		.trim()
		.split(/\s+/)
		.slice(0, 2)
		.map((part) => part.charAt(0).toUpperCase())
		.join("");
}

export function outcomeColor(outcome: Outcome | null | undefined) {
	if (outcome === "win") return tone.lime;
	if (outcome === "loss") return tone.coral;
	if (outcome === "draw") return tone.amber;
	return tone.bone;
}

export function formatDelta(delta: number | undefined) {
	if (delta === undefined || !Number.isFinite(delta)) return "—";
	const rounded = Math.round(delta);
	return rounded > 0 ? `+${rounded}` : `${rounded}`;
}

type ProfileIdentity = { id: string; display_name: string; avatar: string | null };

export function ProfileAvatar({
	name,
	avatar,
	size,
	className,
}: {
	name: string;
	avatar: string | null;
	size: number;
	className?: string;
}) {
	return (
		<Avatar
			className={cn("shrink-0 rounded-[22px]", className)}
			style={{ width: size, height: size }}
		>
			<AvatarImage
				src={avatar ?? undefined}
				fallbackSeed={name}
				alt={name}
				className="object-cover"
			/>
			<AvatarFallback className="rounded-[inherit] bg-[rgb(var(--ds-native-raised))] font-session-display text-ios-display-34 font-black text-[rgb(var(--ds-native-bone))]">
				{initials(name) || "?"}
			</AvatarFallback>
		</Avatar>
	);
}

function RecentFormBar({ stats }: { stats: PlayerProfileStats }) {
	const entries = getRecentSessionForm(stats.recent_form, stats.recent_form_scores);
	const colors = entries.map((entry) => !entry
		? "rgb(var(--ds-native-muted) / 0.18)"
		: entry.band === "good" ? tone.lime : entry.band === "bad" ? tone.coral : tone.amber);
	const labels = { good: "Dobra forma", neutral: "Neutralna forma", bad: "Loša forma" };
	const stops = colors.map((color, index) => `${color} ${index * 20 + 10}%`).join(", ");

	return (
		<div className="space-y-2">
			<div
				aria-hidden="true"
				className="h-2 w-full rounded-[3px]"
				style={{ backgroundImage: `linear-gradient(to right, ${stops})` }}
			/>
			<ol className="grid grid-cols-5 gap-2" aria-label="Forma poslednjih pet termina, od najstarijeg ka najnovijem">
				{entries.map((entry, index) => (
					<li
						key={index}
						className="text-center text-ios-caption2 font-semibold tabular-nums"
						style={{ color: entry ? colors[index] : tone.muted }}
						aria-label={entry ? `${labels[entry.band]}, ${formatDelta(entry.delta)} Elo` : "Nema podatka"}
						title={entry ? `${labels[entry.band]}, ${formatDelta(entry.delta)} Elo` : "Nema podatka"}
					>
						{entry ? formatDelta(entry.delta) : "—"}
					</li>
				))}
			</ol>
		</div>
	);
}

export function ProfileHeader({
	player,
	stats,
	currentElo,
	partner,
}: { player: ProfileIdentity; partner?: ProfileIdentity; stats: PlayerProfileStats | null; currentElo: number }) {
	return (
		<header className="space-y-4 pb-1 pt-3">
			<div className="flex min-w-0 flex-col items-center text-center">
				<div
					className="profile-enter profile-enter-portrait flex max-w-full justify-center overflow-hidden"
					style={{
						WebkitMaskImage: "linear-gradient(to bottom, black 25%, rgb(0 0 0 / 0.65) 48%, rgb(0 0 0 / 0.2) 65%, transparent 82%)",
						maskImage: "linear-gradient(to bottom, black 25%, rgb(0 0 0 / 0.65) 48%, rgb(0 0 0 / 0.2) 65%, transparent 82%)",
					}}
				>
					<ProfileAvatar
						name={player.display_name}
						avatar={player.avatar}
						size={partner ? 140 : 200}
						className="rounded-full"
					/>
					{partner && <ProfileAvatar name={partner.display_name} avatar={partner.avatar} size={140} className="-ml-6 rounded-full" />}

				</div>
				<h1 className="profile-enter profile-enter-name relative z-10 -mt-8 w-full min-w-0 font-session-display text-ios-display-40 font-black uppercase leading-[1.08] tracking-[-0.4px] text-[rgb(var(--ds-native-bone))] [overflow-wrap:anywhere]">
					{partner ? `${player.display_name} + ${partner.display_name}` : player.display_name}
				</h1>
			</div>

			<dl className="profile-enter profile-enter-elo text-center" data-number-entrance>
				<div className="min-w-0">
					<dt className="font-session-label text-ios-label-12 font-semibold uppercase tracking-[1.4px] text-[rgb(var(--ds-native-muted))]">
						{partner ? "Dubl Elo" : "Singl Elo"}
					</dt>
					<dd className="mt-1 font-session-display text-[44px] font-black leading-[48px] tracking-[-0.6px] tabular-nums text-[rgb(var(--ds-native-bone))]">
						<AnimatedNumber value={stats?.elo ?? currentElo} />
					</dd>
				</div>
			</dl>

			{stats && stats.recent_form.length > 0 && (
				<div className="profile-enter profile-enter-form space-y-3 pt-1">
					<p className="font-session-label text-ios-label-12 font-semibold uppercase leading-4 tracking-[0.8px] text-[rgb(var(--ds-native-muted))]">
						Forma <span aria-hidden="true">·</span> Poslednjih 5 termina <span className="float-right normal-case tracking-normal">Elo Δ</span>
					</p>
					<RecentFormBar stats={stats} />
				</div>
			)}
		</header>
	);
}

export function RecordStrip({ stats }: { stats: Pick<PlayerProfileStats, "wins" | "draws" | "losses"> | null }) {
	const metrics: Array<{ outcome: Outcome; value: number }> = [
		{ outcome: "win", value: stats?.wins ?? 0 },
		{ outcome: "draw", value: stats?.draws ?? 0 },
		{ outcome: "loss", value: stats?.losses ?? 0 },
	];

	return (
		<section
			className="profile-enter profile-enter-record grid grid-cols-3 gap-3 border-y border-white/[0.13] py-4"
			data-number-entrance
			aria-label="Rezultati"
		>
			{metrics.map(({ outcome, value }) => (
				<div
					key={outcome}
					className="flex min-w-0 flex-col items-center gap-1.5"
					aria-label={`${outcomeLabels[outcome]}, ${value}`}
				>
					<Image
						src={outcomeAssets[outcome]}
						alt=""
						width={52}
						height={52}
						className="size-[52px] rounded-[9px] object-cover"
					/>
					<strong
						className="font-session-display text-ios-display-24 font-black leading-none tabular-nums"
						style={{ color: outcomeColor(outcome) }}
					>
						<AnimatedNumber value={value} />
					</strong>
					<span className="font-session-label text-ios-label-10 font-semibold tracking-[0.7px] text-[rgb(var(--ds-native-bone))]">
						{outcomeLabels[outcome]}
					</span>
				</div>
			))}
		</section>
	);
}
