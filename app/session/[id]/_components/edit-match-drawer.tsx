"use client";

import { useState, useEffect } from "react";
import {
	Drawer, DrawerContent, DrawerHeader, DrawerTitle, DrawerDescription, DrawerFooter,
} from "@/components/ui/drawer";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { ChevronDown, ChevronUp, ChevronRight, Minus, Plus, X } from "lucide-react";
import {
	matchEditStoredScore, matchEditTotal, parseMatchEditScore, type MatchEditPart,
} from "@/lib/sessions/match-edit";
import { cn } from "@/lib/utils";

type Player = { id: string; name: string; avatar: string | null };

type EditMatchDrawerProps = {
	open: boolean;
	onOpenChange: (open: boolean) => void;
	match: { id: string };
	parts: MatchEditPart[];
	team1Players: Player[];
	team2Players: Player[];
	onEditVideo?: (matchId: string) => void;
	onSave: (team1Score: number, team2Score: number, reason?: string, matchId?: string) => Promise<void>;
	isSaving?: boolean;
	isEloDeferred?: boolean;
};

const partName = (part: MatchEditPart) =>
	part.half === 1 ? "Prvi deo" : part.half === 2 ? "Drugi deo" : "Rezultat";

export function EditMatchDrawer({
	open, onOpenChange, match, parts, team1Players, team2Players, onSave, onEditVideo,
	isSaving = false, isEloDeferred = false,
}: EditMatchDrawerProps) {
	const [selectedID, setSelectedID] = useState(match.id);
	const [team1Score, setTeam1Score] = useState("");
	const [team2Score, setTeam2Score] = useState("");
	const [reason, setReason] = useState("");
	const [showReason, setShowReason] = useState(false);
	const [error, setError] = useState<string | null>(null);
	const [pendingAction, setPendingAction] = useState<{ part: MatchEditPart } | { videoID: string } | null>(null);

	useEffect(() => {
		if (!open) return;
		const part = parts.find((candidate) => candidate.id === match.id);
		setSelectedID(match.id);
		setTeam1Score(part?.team1Score?.toString() ?? "");
		setTeam2Score(part?.team2Score?.toString() ?? "");
		setReason("");
		setShowReason(false);
		setError(null);
		setPendingAction(null);
	}, [match.id, parts, open]);

	const selected = parts.find((part) => part.id === selectedID) ?? parts[0];
	const score1 = parseMatchEditScore(team1Score);
	const score2 = parseMatchEditScore(team2Score);
	const draft = score1 !== null && score2 !== null ? { team1Score: score1, team2Score: score2 } : null;
	const total = matchEditTotal(parts, selectedID, draft);
	const hasChanges = team1Score !== (selected?.team1Score?.toString() ?? "")
		|| team2Score !== (selected?.team2Score?.toString() ?? "");
	const isSplit = parts.length === 2;
	const team1Name = team1Players.map((player) => player.name).join(" + ") || "Nepoznat igrač";
	const team2Name = team2Players.map((player) => player.name).join(" + ") || "Nepoznat igrač";

	const selectPart = (part: MatchEditPart) => {
		if (part.id === selectedID || isSaving) return;
		setSelectedID(part.id);
		setTeam1Score(part.team1Score?.toString() ?? "");
		setTeam2Score(part.team2Score?.toString() ?? "");
		setReason("");
		setShowReason(false);
		setError(null);
	};

	const handleSave = async () => {
		if (!selected || !selected.canEdit || !draft || isSaving) return;
		setError(null);
		const stored = matchEditStoredScore(selected, draft);
		try {
			await onSave(stored.team1Score, stored.team2Score, reason.trim() || undefined, selected.id);
			onOpenChange(false);
		} catch (err) {
			setError(err instanceof Error ? err.message : "Čuvanje rezultata nije uspelo.");
		}
	};

	return (
		<Drawer open={open} onOpenChange={(next) => { if (!isSaving) onOpenChange(next); }} dismissible={!isSaving}>
			<DrawerContent className="match-editor">
				<DrawerHeader className="match-editor-heading">
					<button className="match-editor-close" aria-label="Odustani" disabled={isSaving} onClick={() => onOpenChange(false)}><X size={22} /></button>
					<DrawerTitle className="match-editor-title">Izmeni rezultat</DrawerTitle>
					<DrawerDescription className="sr-only">{team1Name} – {team2Name}. Izaberi deo meča koji želiš da izmeniš.</DrawerDescription>
				</DrawerHeader>
				{isSplit && <div className="match-editor-total" role="status" aria-live="polite">
					<span>{team1Name}</span><div><small>{hasChanges ? "NOVI UKUPAN REZULTAT" : "UKUPNO"}</small><strong>{total ? `${total.team1Score} : ${total.team2Score}` : "– : –"}</strong></div><span>{team2Name}</span>
				</div>}
				<div className="match-editor-scroll">
					{parts.map((part) => {
						const active = part.id === selectedID;
						return <section key={part.id} className={cn("match-editor-half", active && "is-active")}>
							<button className="match-editor-half-heading" aria-expanded={active} aria-controls={`half-${part.id}`} disabled={isSaving || !part.canEdit} onClick={() => {
								if (active) return;
								if (hasChanges || reason.trim()) setPendingAction({ part }); else selectPart(part);
							}}>
								<span><strong>{partName(part)}</strong><small>Runda {part.roundNumber}{!part.canEdit ? " · Nije odigran" : ""}</small></span>
								{!active && <b>{part.team1Score ?? "–"} : {part.team2Score ?? "–"}</b>}
								{active ? <ChevronUp size={23} /> : <ChevronDown size={23} />}
							</button>
							<div id={`half-${part.id}`} hidden={!active}>
								{active && <fieldset disabled={isSaving} className="match-editor-scores" aria-label={`${partName(part)} · runda ${part.roundNumber}`}>
									<ScoreField id="team1-score" name={team1Name} value={team1Score} onChange={setTeam1Score} />
									<span className="match-editor-colon" aria-hidden="true">:</span>
									<ScoreField id="team2-score" name={team2Name} value={team2Score} onChange={setTeam2Score} />
								</fieldset>}
							</div>
						</section>;
					})}
					<div className="match-editor-support">
						{pendingAction && <div role="alert" className="space-y-3 py-3">
							<p>Odbaci nesačuvane izmene pre nego što nastaviš?</p>
							<div className="flex flex-wrap gap-2"><Button variant="outline" onClick={() => setPendingAction(null)}>Nastavi izmenu</Button><Button variant="destructive" onClick={() => {
								if ("part" in pendingAction) selectPart(pendingAction.part); else onEditVideo?.(pendingAction.videoID);
								setPendingAction(null);
							}}>Odbaci izmene</Button></div>
						</div>}
						{!draft && <p role="alert" className="text-destructive">Unesi oba rezultata od 0 do 999.</p>}
						<p className="match-editor-hint">{isSplit && selected ? `Menjaš samo ${partName(selected).toLowerCase()}.` : "Unesi rezultat meča."}</p>
						<button className="match-editor-disclosure" aria-expanded={showReason} disabled={isSaving} onClick={() => setShowReason(!showReason)}>Dodaj razlog <ChevronRight size={18} /></button>
						{showReason && <div className="py-3"><Label htmlFor="edit-reason" className="sr-only">Razlog · opciono</Label><Input id="edit-reason" value={reason} onChange={(event) => setReason(event.target.value)} placeholder="Razlog izmene · opciono" disabled={isSaving} /></div>}
						{onEditVideo && selected && <button className="match-editor-disclosure" disabled={isSaving} onClick={() => {
							if (hasChanges || reason.trim()) setPendingAction({ videoID: selected.id }); else onEditVideo(selected.id);
						}}>Video izabranog dela <ChevronRight size={18} /></button>}
						{error && <p role="alert" className="py-3 text-destructive">{error}</p>}
					</div>
				</div>
				<DrawerFooter className="match-editor-footer">
					<p>{isEloDeferred ? "Elo se računa nakon drugog dela." : "Elo i statistika se ažuriraju nakon čuvanja."}</p>
					<Button className="match-editor-save" onClick={handleSave} disabled={isSaving || Boolean(pendingAction) || !draft || !hasChanges || !selected?.canEdit} isLoading={isSaving} loadingLabel="Čuvanje…">{isSplit ? `Sačuvaj ${selected?.half === 1 ? "prvi" : "drugi"} deo` : "Sačuvaj rezultat"}</Button>
				</DrawerFooter>
			</DrawerContent>
		</Drawer>
	);
}

function ScoreField({ id, name, value, onChange }: {
	id: string; name: string; value: string; onChange: (value: string) => void;
}) {
	const score = parseMatchEditScore(value);
	return <div className="match-editor-score">
		<Label htmlFor={id}>{name}</Label>
		<input id={id} type="text" inputMode="numeric" pattern="[0-9]*" maxLength={3} style={value.length > 2 ? { fontSize: 64 } : undefined} value={value} onChange={(event) => onChange(event.target.value)} aria-label={`Rezultat za ${name}`} />
		<div className="match-editor-steppers">
			<button type="button" aria-label={`Smanji rezultat za ${name}`} disabled={score === null || score <= 0} onClick={() => onChange(String(Math.max(0, (score ?? 0) - 1)))}><Minus size={22} /></button>
			<button type="button" aria-label={`Povećaj rezultat za ${name}`} disabled={score === null || score >= 999} onClick={() => onChange(String(Math.min(999, (score ?? 0) + 1)))}><Plus size={22} /></button>
		</div>
	</div>;
}
