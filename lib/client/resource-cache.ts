type Entry = { value?: unknown; updatedAt: number; pending?: Promise<unknown> };

/** Deduplicate concurrent reads and reuse successful results for a bounded time. */
export function createResourceCache(now = Date.now) {
	const entries = new Map<string, Entry>();
	const prune = () => {
		for (const [key, entry] of entries) {
			if (entries.size <= 100) break;
			if (!entry.pending) entries.delete(key);
		}
	};
	return {
		async load<T>(key: string, loader: () => Promise<T>, maxAgeMs: number, force = false): Promise<T> {
			const existing = entries.get(key);
			if (existing?.pending) return existing.pending as Promise<T>;
			if (!force && existing && now() - existing.updatedAt < maxAgeMs) return existing.value as T;
			const entry: Entry = { updatedAt: 0 };
			const pending = Promise.resolve().then(loader).then(value => {
				if (entries.get(key) === entry) {
					entry.value = value;
					entry.updatedAt = now();
					entry.pending = undefined;
					prune();
				}
				return value;
			}, error => {
				if (entries.get(key) === entry) entries.delete(key);
				throw error;
			});
			entry.pending = pending;
			entries.delete(key);
			entries.set(key, entry);
			// Keep this tab's cache bounded, without evicting in-flight requests.
			prune();
			return pending;
		},
		clear() { entries.clear(); },
	};
}
