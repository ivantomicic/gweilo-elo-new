import type {
	FourPlayerFormat,
	SixPlayerFormat,
} from "@/lib/sessions/schedule";

export function phaseHeader(
	playerCount: number,
	format: FourPlayerFormat | SixPlayerFormat,
	roundNumber: number,
): { title: string; detail?: string } | null {
	if (playerCount === 6 && format === "mixed" && roundNumber === 5) {
		return { title: "ZAVRŠNICA" };
	}
	if (
		format === "singles" &&
		((roundNumber === 1 && (playerCount === 4 || playerCount === 6)) ||
			(roundNumber === 4 && playerCount === 4) ||
			(roundNumber === 6 && playerCount === 6))
	) {
		return {
			title: roundNumber === 1 ? "PRVI DEO" : "DRUGI DEO",
		};
	}
	if (playerCount === 4 && format === "mixed" && roundNumber === 1) {
		return { title: "SINGLOVI", detail: "svako igra protiv svakoga" };
	}
	if (playerCount === 4 && format === "mixed" && roundNumber === 4) {
		return { title: "DUBLOVI", detail: "svako igra sa svakim partnerom" };
	}
	return null;
}

export function SchedulePhaseHeader({
	title,
	detail,
}: {
	title: string;
	detail?: string;
}) {
	return (
		<div className="flex items-baseline justify-center gap-2 pb-1.5 pt-[18px]">
			<p className="text-[11px] leading-[14px] font-black tracking-[0.12em] text-[rgb(var(--ds-native-lime))]">
				{title}
			</p>
			{detail && (
				<>
					<span aria-hidden="true" className="text-white/25">
						·
					</span>
					<p className="text-[11px] leading-[14px] text-[rgb(var(--ds-native-muted))]">
						{detail}
					</p>
				</>
			)}
		</div>
	);
}
