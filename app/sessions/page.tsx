"use client";

import { useEffect, useState, useCallback, useMemo, useRef } from "react";
import Link from "next/link";
import { getSessionAccessory } from "@/lib/navigation/session-accessory";
import { useRouter } from "next/navigation";
import { motion, useReducedMotion } from "framer-motion";
import { AuthGuard } from "@/components/auth/auth-guard";
import { useAuth } from "@/lib/auth/useAuth";
import { Stack } from "@/components/ui/stack";
import { InfiniteScroll } from "@/components/ui/infinite-scroll";
import { PageLoading } from "@/components/ui/loading";
import { fetchClientResource, CLIENT_DATA_CHANGED_EVENT } from "@/lib/client/resources";
import { toSessionCard, type SessionListSummary } from "@/lib/sessions/list-summary";
import {
	SessionCard,
	type SessionCardSession,
} from "@/components/sessions/session-card";
import { SessionsLayout, SessionsState } from "./_components/sessions-layout";
import { t } from "@/lib/i18n";
import { readStaleCache, writeStaleCache } from "@/lib/client/stale-cache";
import { prefetchSessionSummary } from "@/app/session/[id]/_lib/session-summary-client";
import { useActiveSession } from "@/lib/client/use-active-session";

const listTransition = {
	duration: 0.2,
	ease: [0.25, 0.46, 0.45, 0.94] as const,
};

type Session = SessionCardSession & {
	completed_at?: string | null;
};

const PAGE_SIZE = 5;
const SESSIONS_REFRESH_INTERVAL_MS = 60_000;
// Version 4 adds native-parity round progress and performer avatars.
const SESSIONS_CACHE_VERSION = 4;
const SESSIONS_CACHE_MAX_AGE_MS = 12 * 60 * 60 * 1000;

type SessionsCache = {
	sessions: Session[];
	hasMore: boolean;
};

const monthFormatter = new Intl.DateTimeFormat("sr-Latn-RS", {
	month: "long",
	year: "numeric",
});

function groupCompletedSessions(sessions: Session[]) {
	const groups = new Map<string, { title: string; sessions: Session[] }>();

	for (const session of sessions) {
		if (session.status !== "completed") continue;
		const date = new Date(session.created_at);
		const key = `${date.getFullYear()}-${date.getMonth()}`;
		const existing = groups.get(key);
		if (existing) {
			existing.sessions.push(session);
		} else {
			groups.set(key, {
				title: monthFormatter.format(date).toLocaleUpperCase("sr-Latn-RS"),
				sessions: [session],
			});
		}
	}

	return Array.from(groups.values());
}

function sessionCountLabel(count: number) {
	return `${count} ${count === 1 ? "termin" : "termina"}`;
}

function getSessionsCacheKey(userId: string) {
	return `sessions-page:${userId}`;
}

function readCachedSessions(userId: string | undefined) {
	if (!userId) {
		return null;
	}

	return readStaleCache<SessionsCache>(getSessionsCacheKey(userId), {
		maxAgeMs: SESSIONS_CACHE_MAX_AGE_MS,
		version: SESSIONS_CACHE_VERSION,
	});
}

function SessionsPageContent() {
	const { session: authSession, isAuthenticated, role } = useAuth();
	const router = useRouter();
	const shouldReduceMotion = useReducedMotion();
	const {
		activeSession,
		loading: loadingActiveSession,
		error: activeSessionError,
	} = useActiveSession();
	const userId = authSession?.user.id;
	const accessToken = authSession?.access_token;
	const cachedSessions = useMemo(() => readCachedSessions(userId), [userId]);
	const latestRequest = useRef(0);
	const loaded = useRef<Session[]>(cachedSessions?.sessions ?? []);
	const desiredDepth = useRef(Math.max(PAGE_SIZE, loaded.current.length));
	const [sessions, setSessions] = useState<Session[]>(
		() => cachedSessions?.sessions ?? [],
	);
	const [loading, setLoading] = useState(() => !cachedSessions);
	const [loadingMore, setLoadingMore] = useState(false);
	const [hasMore, setHasMore] = useState(() => cachedSessions?.hasMore ?? true);
	const [error, setError] = useState<string | null>(null);
	const reconciledSessions =
		!loadingActiveSession && !activeSessionError
			? sessions.filter(
					(session) =>
						session.status !== "active" ||
						session.id === activeSession?.id,
			  )
			: sessions;
	const visibleSessions =
		activeSession &&
		!reconciledSessions.some((session) => session.id === activeSession.id)
			? [
					{
						...activeSession,
						best_player: null,
						worst_player: null,
					},
					...reconciledSessions,
			  ]
			: reconciledSessions;

	// Fetch sessions with pagination
	const fetchSessions = useCallback(
		async (
			offset: number = 0,
			append: boolean = false,
			options?: { showLoading?: boolean },
		) => {
			const requestId = ++latestRequest.current;
			try {
				if (append) {
					setLoadingMore(true);
				} else if (options?.showLoading ?? true) {
					setLoading(true);
				}
				setError(null);

				if (!accessToken || !userId) {
					setError(t.sessions.error.notAuthenticated);
					return;
				}

				let depth = append ? offset + PAGE_SIZE : desiredDepth.current;
				const anchor = append ? undefined : loaded.current.at(-1);
				desiredDepth.current = Math.max(desiredDepth.current, depth);
				const rows = append ? [...loaded.current] : [];
				let start = append ? offset : 0;
				let nextHasMore = false;
				while (start < depth) {
					const takeLimit = Math.min(99, depth - start);
					const limit = takeLimit + 1;
					const body = await fetchClientResource<{ sessions: SessionListSummary[] }>(
						userId, `/api/sessions?limit=${limit}&offset=${start}`, { force: true },
					);
					if (requestId !== latestRequest.current) return;
					const take = Math.min(takeLimit, body.sessions.length);
					rows.push(...body.sessions.slice(0, take).map(toSessionCard));
					start += take;
					nextHasMore = body.sessions.length > take;
					if (!nextHasMore) break;
					const last = rows.at(-1);
					if (start >= depth && anchor && last &&
						(last.created_at > anchor.created_at || (last.created_at === anchor.created_at && last.id > anchor.id))) {
						// New sessions can push the previous bottom row onto the next page.
						depth += PAGE_SIZE;
					}
				}
				const next = Array.from(new Map(rows.map(row => [row.id, row])).values());
				loaded.current = next;
				desiredDepth.current = Math.max(PAGE_SIZE, next.length);
				setSessions(next);
				setHasMore(nextHasMore);
				writeStaleCache<SessionsCache>(getSessionsCacheKey(userId),
					{ sessions: next, hasMore: nextHasMore }, { version: SESSIONS_CACHE_VERSION });
			} catch (err) {
				if (requestId !== latestRequest.current) return;
				console.error("Error fetching sessions:", err);
				if (options?.showLoading !== false) {
					setError(t.sessions.error.fetchFailed);
				}
			} finally {
				if (requestId === latestRequest.current) {
					setLoading(false);
					setLoadingMore(false);
				}
			}
		},
		[accessToken, userId]
	);

	// Initial load and refetch when user changes
	useEffect(() => {
		if (userId) {
			const cached = readCachedSessions(userId);
			loaded.current = cached?.sessions ?? [];
			desiredDepth.current = Math.max(PAGE_SIZE, loaded.current.length);
			if (cached) {
				setSessions(cached.sessions);
				setHasMore(cached.hasMore);
				setLoading(false);
			} else {
				setSessions([]);
				setHasMore(true);
				setLoading(true);
			}
			setError(null);
			fetchSessions(0, false, { showLoading: !cached });
		}
		return () => { latestRequest.current += 1; };
	}, [userId, fetchSessions]);

	// A database restore or a change from another client can invalidate the
	// hydrated list while this tab remains mounted. Refresh quietly whenever the
	// tab becomes visible and periodically while it stays visible.
	useEffect(() => {
		if (!userId) return;

		const refreshIfVisible = () => {
			if (document.visibilityState === "visible") {
				void fetchSessions(0, false, { showLoading: false });
			}
		};

		window.addEventListener("focus", refreshIfVisible);
		window.addEventListener(CLIENT_DATA_CHANGED_EVENT, refreshIfVisible);
		document.addEventListener("visibilitychange", refreshIfVisible);
		const intervalID = window.setInterval(
			refreshIfVisible,
			SESSIONS_REFRESH_INTERVAL_MS,
		);

		return () => {
			window.clearInterval(intervalID);
			window.removeEventListener("focus", refreshIfVisible);
			window.removeEventListener(CLIENT_DATA_CHANGED_EVENT, refreshIfVisible);
			document.removeEventListener("visibilitychange", refreshIfVisible);
		};
	}, [fetchSessions, userId]);

	useEffect(() => {
		const latestSession = sessions[0];
		const accessToken = authSession?.access_token;
		if (!latestSession || !accessToken) {
			return;
		}

		router.prefetch(`/session/${latestSession.id}`);

		if (latestSession.status === "completed") {
			prefetchSessionSummary(latestSession.id, "singles", accessToken).catch(
				(error) => {
					console.error("Error prefetching latest session summary:", error);
				},
			);
		}
	}, [authSession?.access_token, router, sessions]);

	// Load more handler
	const handleLoadMore = useCallback(() => {
		if (!loadingMore && hasMore) {
			fetchSessions(sessions.length, true);
		}
	}, [fetchSessions, loadingMore, hasMore, sessions.length]);

	const accessory = getSessionAccessory({ isAuthenticated, role, pathname: "/sessions",
		loading: loadingActiveSession || Boolean(activeSessionError), activeSession });
	const desktopAction = accessory && (
		<Link href={accessory.href} aria-label={accessory.ariaLabel}
			className="mb-5 hidden w-fit rounded-full bg-[rgb(var(--ds-native-lime))] px-5 py-2.5 font-bold text-black md:block">
			{accessory.label}
		</Link>
	);

	if (loading) {
		return (
			<SessionsLayout>
				<PageLoading label={t.sessions.loading} />
			</SessionsLayout>
		);
	}

	if (error) {
		return (
			<SessionsLayout>
				<motion.div
					initial={
						shouldReduceMotion ? false : { opacity: 0, y: 8 }
					}
					animate={{ opacity: 1, y: 0 }}
					transition={listTransition}
				>
					<SessionsState message={error} variant="error" />
				</motion.div>
			</SessionsLayout>
		);
	}

	return (
		<SessionsLayout>
			{desktopAction}
			{visibleSessions.length === 0 ? (
				<motion.div
					initial={
						shouldReduceMotion ? false : { opacity: 0, y: 8 }
					}
					animate={{ opacity: 1, y: 0 }}
					transition={listTransition}
				>
					<SessionsState
						message={t.sessions.noSessions}
						variant="empty"
					/>
				</motion.div>
			) : (
				<InfiniteScroll
					hasMore={hasMore}
					loading={loadingMore}
					onLoadMore={handleLoadMore}
				>
					<div className="mx-auto w-full max-w-3xl space-y-[30px]">
						{visibleSessions.some((session) => session.status === "active") && (
							<Stack direction="column" spacing={3}>
								{visibleSessions
									.filter((session) => session.status === "active")
									.map((session, index) => (
										<motion.div
											key={session.id}
											initial={
												shouldReduceMotion
													? false
													: { opacity: 0, y: 12 }
											}
											animate={{ opacity: 1, y: 0 }}
											transition={{
												...listTransition,
												delay: shouldReduceMotion ? 0 : index * 0.03,
											}}
										>
											<SessionCard session={session} />
										</motion.div>
									))}
							</Stack>
						)}

						{groupCompletedSessions(visibleSessions).map((group, index, groups) => (
							<section key={group.title} className="space-y-3">
								<div className="flex items-baseline justify-between gap-4 px-0.5">
									<h2 className="font-session-label text-ios-label-13 font-semibold tracking-[0.138em] text-ds-section-accent">
										{group.title}
									</h2>
									<p className="text-ios-caption font-semibold tracking-wide text-ds-button-muted">
										{(!hasMore || index < groups.length - 1) && sessionCountLabel(group.sessions.length)}
									</p>
								</div>
								<Stack direction="column" spacing={3}>
									{group.sessions.map((session, index) => (
										<motion.div
											key={session.id}
											initial={
												shouldReduceMotion
													? false
													: { opacity: 0, y: 12 }
											}
											animate={{ opacity: 1, y: 0 }}
											transition={{
												...listTransition,
												delay: shouldReduceMotion ? 0 : index * 0.03,
											}}
										>
											<SessionCard session={session} />
										</motion.div>
									))}
								</Stack>
							</section>
						))}
					</div>
				</InfiniteScroll>
			)}
		</SessionsLayout>
	);
}

export default function SessionsPage() {
	return (
		<AuthGuard>
			<SessionsPageContent />
		</AuthGuard>
	);
}
