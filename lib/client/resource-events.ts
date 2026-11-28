export const CLIENT_DATA_CHANGED_EVENT = "gweilo:data-changed";

export function announceClientDataChange() {
	if (typeof window !== "undefined") window.dispatchEvent(new Event(CLIENT_DATA_CHANGED_EVENT));
}
