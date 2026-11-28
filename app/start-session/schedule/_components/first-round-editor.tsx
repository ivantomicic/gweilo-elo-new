"use client";

import { useId, useState } from "react";
import {
	DndContext,
	DragOverlay,
	KeyboardSensor,
	MouseSensor,
	TouchSensor,
	defaultDropAnimationSideEffects,
	pointerWithin,
	rectIntersection,
	useDraggable,
	useDroppable,
	useSensor,
	useSensors,
	type DragEndEvent,
	type DropAnimationSideEffects,
	type KeyboardCoordinateGetter,
} from "@dnd-kit/core";
import { LayoutGroup, motion, useReducedMotion } from "framer-motion";
import { Avatar, AvatarFallback, AvatarImage } from "@/components/ui/avatar";
import { canSwapFirstRoundPlayers } from "@/lib/sessions/first-round";
import type { SessionPlayer, SessionRound } from "@/lib/sessions/schedule";
import { cn } from "@/lib/utils";

const dropDuration = 280;
const dropEasing = "cubic-bezier(0.22, 1, 0.36, 1)";
const hideDropSource = defaultDropAnimationSideEffects({
	styles: { active: { opacity: "0" } },
});

const settlePlayerLabel: DropAnimationSideEffects = (parameters) => {
	const restoreSource = hideDropSource(parameters);
	const label = parameters.dragOverlay.node.querySelector<HTMLElement>(
		"[data-player-label]",
	);
	const animations: Animation[] = [];
	if (label) {
		const parts = Array.from(
			label.querySelectorAll<HTMLElement>("[data-player-part]"),
		);
		const before = parts.map((part) => part.getBoundingClientRect());
		const scale = label.offsetWidth
			? label.getBoundingClientRect().width / label.offsetWidth
			: 1;
		// The overlay also changes sides: move its name/avatar into the final
		// arrangement during the drop, rather than flipping them at handoff.
		label.style.flexDirection =
			parameters.active.node.dataset.trailing === "true"
				? "row-reverse"
				: "row";
		parts.forEach((part, index) => {
			const after = part.getBoundingClientRect();
			animations.push(
				part.animate(
					[
						{
							transform: `translate(${(before[index].left - after.left) / scale}px, ${(before[index].top - after.top) / scale}px)`,
						},
						{ transform: "translate(0, 0)" },
					],
					{ duration: dropDuration, easing: dropEasing, fill: "forwards" },
				),
			);
		});
		if (label.parentElement) {
			animations.push(
				label.parentElement.animate(
					[{ transform: "scale(1.025)" }, { transform: "scale(1)" }],
					{ duration: dropDuration, easing: dropEasing, fill: "forwards" },
				),
			);
		}
	}
	return () => {
		restoreSource?.();
		animations.forEach((animation) => animation.cancel());
	};
};

const keyboardCoordinates: KeyboardCoordinateGetter = (
	event,
	{ currentCoordinates, context },
) => {
	const direction = {
		ArrowLeft: [-1, 0],
		ArrowRight: [1, 0],
		ArrowUp: [0, -1],
		ArrowDown: [0, 1],
	}[event.code];
	const current = context.over?.rect ?? context.collisionRect;
	if (!direction || !current) return;
	event.preventDefault();
	const candidates = context.droppableContainers
		.getEnabled()
		.flatMap((container) => {
			const rect = context.droppableRects.get(container.id);
			if (!rect || container.id === context.over?.id) return [];
			const dx =
				rect.left + rect.width / 2 - (current.left + current.width / 2);
			const dy =
				rect.top + rect.height / 2 - (current.top + current.height / 2);
			const forward = dx * direction[0] + dy * direction[1];
			const sideways = Math.abs(direction[0] ? dy : dx);
			// Content-sized labels have slightly different centers even in the
			// same column. Keep arrow movement in its intended direction.
			if (forward < 1 || forward < sideways) return [];
			return [{ rect, distance: dx * dx + dy * dy }];
		})
		.sort((a, b) => a.distance - b.distance);
	const next = candidates[0]?.rect;
	return next
		? {
				x: currentCoordinates.x + next.left - current.left,
				y: currentCoordinates.y + next.top - current.top,
			}
		: undefined;
};

type Props = {
	round: SessionRound;
	players: SessionPlayer[];
	forbiddenPairs: string[][];
	disabled?: boolean;
	reducedMotion?: boolean;
	onSwap: (sourceId: string, targetId: string) => void;
	onDraggingChange: (dragging: boolean) => void;
};

export function FirstRoundEditor({
	round,
	players,
	forbiddenPairs,
	disabled,
	reducedMotion,
	onSwap,
	onDraggingChange,
}: Props) {
	const id = useId();
	const systemReducedMotion = useReducedMotion();
	const reduceMotion = reducedMotion ?? systemReducedMotion;
	const [activeId, setActiveId] = useState<string | null>(null);
	const [keyboardDrag, setKeyboardDrag] = useState(false);
	const sensors = useSensors(
		useSensor(MouseSensor, { activationConstraint: { distance: 5 } }),
		useSensor(TouchSensor, {
			activationConstraint: { delay: 300, tolerance: 8 },
		}),
		useSensor(KeyboardSensor, {
			coordinateGetter: keyboardCoordinates,
			scrollBehavior: "auto",
		}),
	);
	const playing = round.matches.flatMap((match) => match.players);
	const resting = players.filter(
		(player) => !playing.some((other) => other.id === player.id),
	);
	const slotted = [...playing, ...resting];
	const active = slotted.find((player) => player.id === activeId);
	const activeIndex = slotted.findIndex((player) => player.id === activeId);
	const animated = !reduceMotion && !keyboardDrag;

	function finishDrag(event?: DragEndEvent) {
		if (event?.over && event.active.id !== event.over.id) {
			onSwap(String(event.active.id), String(event.over.id));
		}
		setActiveId(null);
		onDraggingChange(false);
	}

	return (
		<article
			className="relative pb-[22px] after:pointer-events-none after:absolute after:inset-x-0 after:bottom-[22px] after:border-t after:border-ds-button-hairline/[0.055]"
			aria-labelledby={`${id}-title`}
		>
			<h2
				id={`${id}-title`}
				className="py-[11px] text-center font-body text-[17px] leading-[22px] font-bold"
			>
				Runda 1 · {round.matches.length}{" "}
				{round.matches.length === 1 ? "meč" : "meča"}
			</h2>
			<p
				id={`${id}-hint`}
				className="mx-auto mb-3 max-w-sm text-center text-[12px] leading-[15px] text-[rgb(var(--ds-native-muted))]"
			>
				Zadrži i prevuci igrača na drugog da zamene mesta. Ostale runde se
				prilagođavaju.
			</p>
			<DndContext
				id={id}
				sensors={sensors}
				autoScroll={false}
				collisionDetection={(args) =>
					args.pointerCoordinates ? pointerWithin(args) : rectIntersection(args)
				}
				onDragStart={({ active, activatorEvent }) => {
					setActiveId(String(active.id));
					setKeyboardDrag(activatorEvent.type === "keydown");
					onDraggingChange(true);
				}}
				onDragEnd={finishDrag}
				onDragCancel={() => finishDrag()}
				accessibility={{
					screenReaderInstructions: {
						draggable:
							"Pritisni razmak da podigneš igrača, strelice da izabereš mesto, pa razmak da zameniš igrače. Escape otkazuje.",
					},
					announcements: {
						onDragStart: ({ active }) =>
							`Podignut igrač ${players.find((p) => p.id === active.id)?.name}.`,
						onDragOver: ({ active, over }) =>
							over && over.id !== active.id
								? `Zamena sa ${players.find((p) => p.id === over.id)?.name}. ${canSwapFirstRoundPlayers(round, String(active.id), String(over.id), forbiddenPairs) ? "" : "Ova zamena nije dozvoljena za izabrane timove."}`
								: undefined,
						onDragEnd: ({ active, over }) =>
							over &&
							over.id !== active.id &&
							canSwapFirstRoundPlayers(
								round,
								String(active.id),
								String(over.id),
								forbiddenPairs,
							)
								? "Igrači su zamenjeni. Raspored je prilagođen."
								: "Raspored nije promenjen.",
						onDragCancel: () =>
							"Prevlačenje je otkazano. Raspored nije promenjen.",
					},
				}}
			>
				<LayoutGroup id={id}>
					<div className="relative isolate grid grid-cols-[minmax(0,1fr)_20px_minmax(0,1fr)] items-center gap-x-2">
						{slotted.map((player, index) => {
							const isResting = index >= playing.length;
							return (
								<PlayerSlot
									key={player.id}
									player={player}
									activeId={activeId}
									forbidden={
										activeId !== null &&
										!canSwapFirstRoundPlayers(
											round,
											activeId,
											player.id,
											forbiddenPairs,
										)
									}
									trailing={!isResting && index % 2 === 0}
									row={Math.floor(index / 2) + 1}
									column={isResting || index % 2 === 1 ? 3 : 1}
									resting={isResting}
									disabled={disabled}
									animated={animated}
									hintId={`${id}-hint`}
								/>
							);
						})}
						{round.matches.map((_, index) => (
							<span
								key={`vs-${index}`}
								aria-hidden="true"
								style={{ gridRow: index + 1, gridColumn: 2 }}
								className="text-center text-[11px] font-black text-[rgb(var(--ds-native-muted))]"
							>
								VS
							</span>
						))}
						{resting.length > 0 && (
							<span
								style={{
									gridRow: round.matches.length + 1,
									gridColumn: "1 / 3",
								}}
								className="text-ios-caption text-[rgb(var(--ds-native-muted))]"
							>
								Pauzira
							</span>
						)}
						{slotted
							.filter((_, index) => index % 2 === 0 && index > 0)
							.map((player, index) => (
								<span
									key={`divider-${player.id}`}
									aria-hidden="true"
									style={{ gridRow: index + 2, gridColumn: "1 / -1" }}
									className="pointer-events-none self-stretch border-t border-ds-button-hairline/[0.055]"
								/>
							))}
					</div>
				</LayoutGroup>
				<DragOverlay
					zIndex={80}
					transition={keyboardDrag || reduceMotion ? "none" : undefined}
					dropAnimation={
						animated
							? {
									duration: dropDuration,
									easing: dropEasing,
									sideEffects: settlePlayerLabel,
								}
							: null
					}
				>
					{active ? (
						<div
							aria-hidden="true"
							className="flex min-h-11 items-center rounded-xl border-[1.5px] border-[rgb(var(--ds-native-lime))] bg-[rgb(var(--ds-native-surface))] px-1.5 shadow-xl"
							style={{ transform: animated ? "scale(1.025)" : undefined }}
						>
							<PlayerLabel
								player={active}
								trailing={activeIndex < playing.length && activeIndex % 2 === 0}
								animated={false}
							/>
						</div>
					) : null}
				</DragOverlay>
			</DndContext>
		</article>
	);
}

function PlayerSlot({
	player,
	activeId,
	forbidden,
	trailing,
	row,
	column,
	resting,
	disabled,
	animated,
	hintId,
}: {
	player: SessionPlayer;
	activeId: string | null;
	forbidden: boolean;
	trailing: boolean;
	row: number;
	column: number;
	resting: boolean;
	disabled?: boolean;
	animated: boolean;
	hintId: string;
}) {
	const draggable = useDraggable({ id: player.id, disabled });
	const droppable = useDroppable({ id: player.id, disabled });
	return (
		<motion.button
			type="button"
			layout={animated ? "position" : false}
			transition={{ layout: { type: "spring", duration: 0.28, bounce: 0 } }}
			ref={(node) => {
				draggable.setNodeRef(node);
				droppable.setNodeRef(node);
			}}
			{...draggable.attributes}
			{...draggable.listeners}
			disabled={disabled}
			aria-label={`${player.name}${resting ? ", pauzira" : ""}`}
			aria-describedby={hintId}
			data-trailing={trailing}
			style={{
				gridRow: row,
				gridColumn: column,
			}}
			className={cn(
				"relative z-10 my-2 flex min-h-11 w-fit min-w-11 max-w-full touch-manipulation cursor-grab select-none items-center rounded-xl border-[1.5px] border-transparent px-1.5 [-webkit-touch-callout:none] active:cursor-grabbing focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ds-button-accent-bright disabled:cursor-default",
				trailing ? "justify-self-end" : "justify-self-start",
				activeId === player.id && "opacity-0",
				droppable.isOver &&
					activeId !== player.id &&
					(forbidden
						? "border-[rgb(var(--ds-native-amber))]"
						: "border-[rgb(var(--ds-native-lime))]"),
			)}
		>
			<PlayerLabel player={player} trailing={trailing} animated={animated} />
		</motion.button>
	);
}

function PlayerLabel({
	player,
	trailing,
	animated,
}: {
	player: SessionPlayer;
	trailing: boolean;
	animated: boolean;
}) {
	return (
		<span
			data-player-label
			className={cn(
				"flex w-full min-w-0 items-center gap-[7px]",
				trailing && "flex-row-reverse",
			)}
		>
			<motion.span
				data-player-part
				layout={animated ? "position" : false}
				transition={{ layout: { type: "spring", duration: 0.28, bounce: 0 } }}
				className="shrink-0"
			>
				<Avatar className="size-[30px] ring-1 ring-[rgb(var(--ds-native-purple)/0.35)]">
					<AvatarImage
						src={player.avatar ?? undefined}
						fallbackSeed={player.name}
						alt=""
					/>
					<AvatarFallback className="bg-ds-surface-raised text-ios-label-10 font-semibold">
						{player.name.charAt(0).toUpperCase()}
					</AvatarFallback>
				</Avatar>
			</motion.span>
			<motion.span
				data-player-part
				layout={animated ? "position" : false}
				transition={{ layout: { type: "spring", duration: 0.28, bounce: 0 } }}
				className={cn(
					"min-w-0 text-[12px] font-semibold leading-4",
					trailing ? "text-right" : "text-left",
				)}
			>
				{player.name}
				{player.isPlaceholder && (
					<span className="block text-ios-caption2 text-[rgb(var(--ds-native-amber))]">
						Bez ELO-a
					</span>
				)}
			</motion.span>
		</span>
	);
}
