import { createAuthenticatedFetch } from "@/lib/auth/authenticated-fetch-core";
import { supabase } from "@/lib/supabase/client";
import { announceClientDataChange } from "@/lib/client/resource-events";

export { AuthSessionUnavailableError } from "@/lib/auth/authenticated-fetch-core";

const fetchWithAuthentication = createAuthenticatedFetch(supabase.auth);

export async function authenticatedFetch(input: RequestInfo | URL, init?: RequestInit) {
	const response = await fetchWithAuthentication(input, init);
	const method = (init?.method ?? (input instanceof Request ? input.method : "GET")).toUpperCase();
	if (response.ok && method !== "GET" && method !== "HEAD") announceClientDataChange();
	return response;
}
