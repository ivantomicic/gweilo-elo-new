export const DEFAULT_SUPABASE_PAGE_SIZE = 1_000;

type SupabasePageResult<T> = {
	data: T[] | null;
	error: unknown;
};

export async function fetchAllQueryPages<T>(
	fetchPage: (
		from: number,
		to: number,
	) => PromiseLike<SupabasePageResult<T>>,
	pageSize = DEFAULT_SUPABASE_PAGE_SIZE,
): Promise<T[]> {
	if (!Number.isInteger(pageSize) || pageSize <= 0) {
		throw new Error("Supabase page size must be a positive integer");
	}

	const rows: T[] = [];

	while (true) {
		const from = rows.length;
		const { data, error } = await fetchPage(from, from + pageSize - 1);

		if (error) throw error;

		const page = data ?? [];
		rows.push(...page);

		if (page.length < pageSize) {
			return rows;
		}
	}
}

/** Bound URL length as well as response size for growing history lookups. */
export async function fetchQueryByIds<T>(
	ids: string[],
	fetchPage: (ids: string[], from: number, to: number) => PromiseLike<SupabasePageResult<T>>,
): Promise<T[]> {
	const uniqueIds = [...new Set(ids)];
	const rows: T[] = [];
	for (let offset = 0; offset < uniqueIds.length; offset += 400) {
		const requests: Promise<T[]>[] = [];
		for (let start = offset; start < Math.min(offset + 400, uniqueIds.length); start += 100) {
			const chunk = uniqueIds.slice(start, start + 100);
			requests.push(fetchAllQueryPages((from, to) => fetchPage(chunk, from, to)));
		}
		rows.push(...(await Promise.all(requests)).flat());
	}
	return rows;
}
