# Statistics and session loading

Apply `supabase/migrations/20261017182851_optimize_statistics_and_session_summaries.sql`
before deploying the backend, then release the iOS client. The backend and new
iOS session list depend on the new projection tables and RPCs. Existing installed
iOS clients can continue using their current endpoints during this rollout.

The migration backfills ranking eligibility from managed auth metadata. A private
trigger maintains that projection on account creation, role changes, disabled
access, and deletion. Authentication is still verified on every API request;
this projection only determines leaderboard eligibility. Both new tables have
RLS enabled and are accessible only to the server's service role.

Recent form aggregates are stored per session in `statistics_session_forms`.
Match, Elo-history, snapshot, and session changes advance a transaction-scoped
session revision. The cache also fingerprints preceding revisions because a
doubles delta depends on its preceding snapshot. An earlier edit or deletion
invalidates the affected suffix. Cold aggregates load in batches of 20; warm
rebuilds transfer aggregate payloads without reading historical match rows.
The first authenticated statistics request populates this cache.

Rank duration caches the rank-start timestamps for 60 seconds, keyed by the
current ranked entities, category, threshold, and latest completed session.
Existing `statistics` tag invalidation covers submissions, imports, edits,
deletions, force-close, and relevant account changes. Days are calculated from
the timestamp on each response so cached values age correctly.

Home, rankings, and session history refresh at 60-second intervals while visible.
Missions reuse results for five minutes. Active-session protection still refreshes
every 15 seconds. Successful web scoring and session mutations invalidate shared
client resources immediately. Concurrent focus, visibility, and timer refreshes
share in-flight requests. The homepage publishes rankings, history, missions,
and sessions independently as they arrive.

`GET /api/sessions?limit=30&offset=0` returns compact session summaries, including
both scheduled and completed match counts. Web cards retain scheduled counts;
native cards retain completed counts. Active-session checks use the same SQL
aggregate. Session pagination is bounded to 100 rows per request and validated
before querying.

## Verification

- Run `npm run type-check`, `npm run build`, and the statistics, auth, Elo,
  sessions, home-entrance, and ranking-entrance test scripts.
- Run `tests/sql/performance-projections.test.sql` with `psql -f` against an
  empty disposable database. It creates fixture schemas and roles, includes
  the migration, and checks permissions, account updates/deletion, pagination,
  large-session counts, baseline inputs, and revision invalidation.
- Run `GweiloTests/NotificationModelsTests` in an iOS simulator. Its fixtures
  verify the compact API request and completed-count decoding.
- In staging, compare cold and warm statistics latency, database request counts,
  and bytes transferred. Check a completed session, a pending round, score edits,
  and account eligibility changes. Capture query plans before adding indexes.

The form refactor was also compared read-only with the previous full-history
algorithm over 95 existing completed sessions, 1,225 completed matches, and
2,254 Elo snapshots; all deltas and form scores matched exactly.
