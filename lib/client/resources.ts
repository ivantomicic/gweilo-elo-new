"use client";

import { authenticatedFetch } from "@/lib/auth/authenticated-fetch";
import { createResourceCache } from "./resource-cache";
import { CLIENT_DATA_CHANGED_EVENT, announceClientDataChange } from "./resource-events";
export { CLIENT_DATA_CHANGED_EVENT } from "./resource-events";

const resources = createResourceCache();
if (typeof window !== "undefined") window.addEventListener(CLIENT_DATA_CHANGED_EVENT, () => resources.clear());

export function invalidateClientResources() {
	resources.clear();
	announceClientDataChange();
}

export function fetchClientResource<T>(
	userId: string, url: string, options: { maxAgeMs?: number; force?: boolean } = {},
) {
	return resources.load(`${userId}:${url}`, async () => {
		const response = await authenticatedFetch(url, { cache: "no-store" });
		if (!response.ok) throw new Error(response.status === 401
			? "Authentication could not be refreshed."
			: "Could not load the requested data.");
		return response.json() as Promise<T>;
	}, options.maxAgeMs ?? 60_000, options.force);
}
