import { createHash } from "node:crypto";
import { computeSessionForm, mergeSessionForms, type FormSessionRecord, type FormMatchRecord,
	type FormHistoryRecord, type FormSnapshotRecord, type RecentFormMaps } from "./session-form";

export type StoredForm = {
	statistics_revision: number | string;
	baseline_revision: string;
	payload_version: number;
	payload: RecentFormMaps;
};
export type SessionRevision = FormSessionRecord & {
	statistics_revision: number | string;
	statistics_session_forms: StoredForm | null;
};
export type FormInput = {
	matches: FormMatchRecord[];
	history: FormHistoryRecord[];
	snapshots: FormSnapshotRecord[];
	baselines: Array<{ player_id: string; elo: number | string }>;
};
export type FormRecord = StoredForm & { session_id: string };
const FORM_PAYLOAD_VERSION = 1;

export async function loadSessionForms(sessions: SessionRevision[], { loadInputs, saveForms }: {
	loadInputs: (sessionIds: string[]) => Promise<Array<{ session_id: string; inputs: FormInput }>>;
	saveForms: (records: FormRecord[]) => Promise<void>;
}): Promise<RecentFormMaps> {
	const forms = new Map<string, RecentFormMaps>();
	const revision = createHash("sha256");
	const missing: Array<{ session: SessionRevision; baselineRevision: string }> = [];
	for (const session of sessions) {
		// A historical edit/deletion invalidates the dependent doubles suffix.
		revision.update(JSON.stringify([session.id, session.statistics_revision]));
		const baselineRevision = revision.copy().digest("hex");
		const cached = session.statistics_session_forms;
		if (cached?.payload_version === FORM_PAYLOAD_VERSION &&
			String(cached.statistics_revision) === String(session.statistics_revision) &&
			cached.baseline_revision === baselineRevision) {
			forms.set(session.id, cached.payload);
		} else {
			missing.push({ session, baselineRevision });
		}
	}
	// Cold starts use bounded bulk reads, instead of one request per session.
	for (let offset = 0; offset < missing.length; offset += 20) {
		const batch = missing.slice(offset, offset + 20);
		const data = await loadInputs(batch.map(({ session }) => session.id));
		const inputs = new Map(data.map(row => [row.session_id, row.inputs]));
		const records = batch.map(({ session, baselineRevision }) => {
			const input = inputs.get(session.id);
			if (!input) throw new Error(`Session changed while loading form: ${session.id}`);
			const payload = computeSessionForm({ session, ...input });
			forms.set(session.id, payload);
			return {
				session_id: session.id, statistics_revision: session.statistics_revision,
				baseline_revision: baselineRevision, payload_version: FORM_PAYLOAD_VERSION, payload,
			};
		});
		await saveForms(records);
	}
	return mergeSessionForms(sessions.map(session => forms.get(session.id)!));
}
