import assert from "node:assert/strict";
import test from "node:test";
import { loadSessionForms, type FormRecord, type FormInput, type SessionRevision } from "../../lib/statistics/session-form-loader";

test("persisted aggregates reuse history and invalidate only the dependent suffix after edits/deletion", async () => {
	const sessions: SessionRevision[] = Array.from({ length: 45 }, (_, i) => ({
		id: String(i), created_at: `2026-01-01T00:00:${String(i).padStart(2, "0")}Z`,
		completed_at: "2026-01-01", player_count: 4, statistics_revision: 1, statistics_session_forms: null,
	}));
	const records = new Map<string, FormRecord>();
	const batches: string[][] = [];
	const io = {
		async loadInputs(ids: string[]) {
			batches.push(ids);
			return ids.map(session_id => ({ session_id, inputs: { matches: [], history: [], snapshots: [], baselines: [] } as FormInput }));
		},
		async saveForms(rows: FormRecord[]) { rows.forEach(row => records.set(row.session_id, row)); },
	};
	const manifest = () => sessions.map(session => ({ ...session, statistics_session_forms: records.get(session.id) ?? null }));
	await loadSessionForms(manifest(), io);
	assert.deepEqual(batches.map(batch => batch.length), [20, 20, 5]);
	batches.length = 0;
	await loadSessionForms(manifest(), io);
	assert.equal(batches.length, 0, "warm rebuilds must fetch zero old match rows");
	sessions[44].statistics_revision = 2;
	await loadSessionForms(manifest(), io);
	assert.deepEqual(batches.flat(), ["44"]);
	batches.length = 0;
	sessions[42].statistics_revision = 2;
	await loadSessionForms(manifest(), io);
	assert.deepEqual(batches.flat(), ["42", "43", "44"]);
	batches.length = 0;
	sessions.splice(42, 1);
	await loadSessionForms(manifest(), io);
	assert.deepEqual(batches.flat(), ["43", "44"], "deleting a baseline invalidates its dependents");
});
