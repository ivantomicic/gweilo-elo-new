import Foundation
import Observation
import WidgetKit

nonisolated struct HomeDashboardSnapshot: Codable, Equatable, Sendable {
    let topThreeSinglesPlayers: [RankingEntry]
    let currentUserLatestSessionDelta: Double?
    let currentUserLatestFormScore: Double?
    let currentUserFirstName: String
    let savedAt: Date
    var currentUserVocativeName: String? = nil
    var sessions: [SessionSummary]? = nil
    var singlesRankings: [RankingEntry]? = nil
    var doublesPlayerRankings: [RankingEntry]? = nil
    var doublesTeamRankings: [RankingEntry]? = nil
    var rankingEligibility: RankingEligibility? = nil
    var availableSessionPlayers: [SessionCreationPlayer]? = nil
    var missionSnapshot: RivalryMissionSnapshot? = nil
    var primaryLoadedAt: Date? = nil
    var missionLoadedAt: Date? = nil
    var currentUserEloHistory: PlayerEloHistory? = nil
}

struct HomeLatestSessionPerformance: Equatable, Sendable {
    let delta: Double?
    let formScore: Double?

    static func resolve(
        cachedDelta: Double?,
        cachedFormScore: Double?,
        history: PlayerEloHistory?
    ) -> HomeLatestSessionPerformance {
        guard let historyDelta = history?.latestSessionDelta else {
            return HomeLatestSessionPerformance(
                delta: cachedDelta,
                formScore: cachedFormScore
            )
        }

        return HomeLatestSessionPerformance(
            delta: historyDelta,
            formScore: cachedFormScore
        )
    }
}

private extension PlayerEloHistory {
    // Older versions persisted profile-length histories in the launch snapshot.
    var homeWindow: Self {
        var ids = Set<UUID>()
        var dates = Set<Date>()
        let recent = points.reversed().prefix { point in
            if let id = point.sessionID { ids.insert(id) } else { dates.insert(point.date) }
            return ids.count + dates.count <= 8
        }
        return Self(points: Array(recent.reversed()), currentElo: currentElo)
    }

    var latestSessionDelta: Double? {
        let matchPoints = points.filter { $0.match > 0 }
        guard let latestPoint = matchPoints.last else { return nil }

        let latestSessionPoints = matchPoints.reversed().prefix { point in
            if let latestSessionID = latestPoint.sessionID {
                return point.sessionID == latestSessionID
            }
            return point.sessionID == nil && point.date == latestPoint.date
        }
        let deltas = latestSessionPoints.compactMap(\.delta)
        guard !deltas.isEmpty else { return nil }
        return deltas.reduce(0, +)
    }
}

// UserDefaults is thread-safe. All asynchronous snapshot writes share a FIFO queue,
// including writes from successive store instances for the same account.
nonisolated struct HomeDashboardSnapshotStore: @unchecked Sendable {
    private static let writer = DispatchQueue(label: "gweilo.home-snapshot", qos: .utility)

    func enqueue(_ snapshot: HomeDashboardSnapshot, for userID: UUID) {
        Self.writer.async { save(snapshot, for: userID) }
    }

    func finishWrites() async {
        await withCheckedContinuation { continuation in
            Self.writer.async { continuation.resume() }
        }
    }

    private let defaults: UserDefaults
    private let keyPrefix = "home-dashboard-snapshot-v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(for userID: UUID) -> HomeDashboardSnapshot? {
        guard let data = defaults.data(forKey: key(for: userID)) else {
            return nil
        }
        return try? JSONDecoder().decode(
            HomeDashboardSnapshot.self,
            from: data
        )
    }

    func save(_ snapshot: HomeDashboardSnapshot, for userID: UUID) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key(for: userID))
    }

    private func key(for userID: UUID) -> String {
        "\(keyPrefix)-\(userID.uuidString.lowercased())"
    }
}

struct ExpiringCache<Key: Hashable, Value> {
    private struct Entry {
        let value: Value
        let storedAt: Date
    }

    private var entries: [Key: Entry] = [:]
    let lifetime: TimeInterval

    init(lifetime: TimeInterval) {
        self.lifetime = lifetime
    }

    func cachedValue(for key: Key) -> Value? {
        entries[key]?.value
    }

    func freshValue(for key: Key, at date: Date = .now) -> Value? {
        guard let entry = entries[key],
              date.timeIntervalSince(entry.storedAt) < lifetime else {
            return nil
        }
        return entry.value
    }

    mutating func insert(_ value: Value, for key: Key, at date: Date = .now) {
        entries[key] = Entry(value: value, storedAt: date)
    }

    mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
    }

    mutating func removeValue(for key: Key) {
        entries.removeValue(forKey: key)
    }
}

@Observable
@MainActor
final class AppDataStore {
    private static let profileCacheLifetime: TimeInterval = 5 * 60
    private static let sessionDetailCacheLifetime: TimeInterval = 2 * 60
    private static let primaryRefreshLifetime: TimeInterval = 90
    private static let missionRefreshLifetime: TimeInterval = 5 * 60

    private(set) var sessions: [SessionSummary] = []
    private(set) var singlesRankings: [RankingEntry] = []
    private(set) var doublesPlayerRankings: [RankingEntry] = []
    private(set) var doublesTeamRankings: [RankingEntry] = []
    private(set) var topThreeSinglesPlayers: [RankingEntry] = []
    private(set) var rankingEligibility = RankingEligibility.fallback
    private(set) var cachedAvailableSessionPlayers: [SessionCreationPlayer] = []
    private(set) var hasLoadedAvailableSessionPlayers = false
    private(set) var cachedCalculatorPlayers: [EloCalculatorPlayer] = []
    private(set) var hasLoadedCalculatorPlayers = false
    private(set) var clubActiveSessionID: UUID?
    private(set) var hasCheckedActiveSession = false
    private(set) var canManageSessions: Bool
    private(set) var isAdmin: Bool
    private(set) var missionSnapshot: RivalryMissionSnapshot?
    private(set) var isMissionsLoading = false
    private(set) var hasLoadedMissions = false
    private(set) var missionsErrorMessage: String?
    private(set) var currentUserEloHistory: PlayerEloHistory?
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var hasCompletedInitialHomeLoad = false
    private(set) var errorMessage: String?
    private(set) var hasLoadedRankings = false
    private(set) var hasLoadedSessions = false
    private(set) var isRankingsLoading = false
    private(set) var isSessionsLoading = false
    private(set) var rankingsErrorMessage: String?
    private(set) var sessionsErrorMessage: String?

    private(set) var hasMoreSessions = true
    private(set) var isLoadingOlderSessions = false
    private var archiveDepth = 30
    private var archiveRevision = 0

    func linkedSession(_ id: UUID) async throws -> SessionSummary? {
        try await client.fetchSessions(limit: 1, id: id).first
    }

    func loadOlderSessions() async {
        guard hasMoreSessions, !isSessionsLoading, !isLoadingOlderSessions else { return }
        isLoadingOlderSessions = true
        defer { isLoadingOlderSessions = false }
        let revision = archiveRevision
        do {
            let page = try await client.fetchSessions(limit: 31, offset: sessions.count)
            guard revision == archiveRevision, isActiveStore, !Task.isCancelled else { return }
            let existing = Set(sessions.map(\.id))
            sessions += page.prefix(30).filter { !existing.contains($0.id) }
            archiveDepth = max(30, sessions.count)
            hasMoreSessions = page.count > 30
            sessionsErrorMessage = nil
        } catch {
            if revision == archiveRevision && isActiveStore && !Task.isCancelled {
                sessionsErrorMessage = AppNetwork.message(for: error)
            }
        }
    }

    private var client: SupabaseDataClient
    private var apiClient: GweiloAPIClient
    private var missionsClient: RivalryMissionsClient
    private let configuration: AppConfiguration
    private let requestExecutor: AuthenticatedRequestExecutor?
    private let networkSession: URLSession
    @ObservationIgnored private var snapshotBatchDepth = 0
    @ObservationIgnored private var snapshotDirty = false
    @ObservationIgnored private var homeHistoryLoadedAt: Date?
    private let homeSnapshotStore: HomeDashboardSnapshotStore
    private let widgetSnapshotStore: GweiloWidgetSnapshotStore
    private var homeLatestSessionDelta: Double?
    private var homeLatestSessionFormScore: Double?
    private var homeCurrentUserFirstName: String?
    private var homeCurrentUserVocativeName: String?
    @ObservationIgnored
    private var playerHistoryCache = ExpiringCache<UUID, PlayerEloHistory>(
        lifetime: profileCacheLifetime
    )
    @ObservationIgnored
    private var headToHeadCache = ExpiringCache<UUID, PlayerHeadToHead>(
        lifetime: profileCacheLifetime
    )
    @ObservationIgnored
    private var doublesProfileCache = ExpiringCache<UUID, DoublesTeamProfile>(
        lifetime: profileCacheLifetime
    )
    @ObservationIgnored
    private var doublesHistoryCache = ExpiringCache<UUID, PlayerEloHistory>(
        lifetime: profileCacheLifetime
    )
    @ObservationIgnored
    private var sessionDetailCache = ExpiringCache<UUID, SessionDetail>(
        lifetime: sessionDetailCacheLifetime
    )
    @ObservationIgnored
    private var sessionDetailRequests: [UUID: Task<SessionDetail, Error>] = [:]
    @ObservationIgnored
    private var availablePlayersRequest: Task<
        [SessionCreationPlayer], Error
    >?
    @ObservationIgnored
    private var currentUserHistoryRequest: Task<PlayerEloHistory, Error>?
    @ObservationIgnored
    private var postRoundSubmissionRefreshTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored
    private var loadWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored
    private var needsFollowupRefresh = false
    @ObservationIgnored
    private var isCurrentLoadForced = false
    @ObservationIgnored private var isCurrentLoadIncludingDoubles = false
    @ObservationIgnored private var needsFullRankings = false
    @ObservationIgnored private var lastFullRankingsLoadAt: Date?
    @ObservationIgnored
    private var isRefreshingAuxiliaryData = false
    @ObservationIgnored
    private var lastSuccessfulLoadAt: Date?
    @ObservationIgnored
    private var lastMissionLoadAt: Date?
    @ObservationIgnored
    private var isActiveStore = true
    @ObservationIgnored
    private var locallyStartedSessionID: UUID?
    let currentUserID: UUID
    private(set) var authenticatedUserFallbackName: String

    init(
        configuration: AppConfiguration,
        session: AuthSession,
        homeSnapshotStore: HomeDashboardSnapshotStore =
            HomeDashboardSnapshotStore(),
        widgetSnapshotStore: GweiloWidgetSnapshotStore =
            GweiloWidgetSnapshotStore(),
        requestExecutor: AuthenticatedRequestExecutor? = nil,
        networkSession: URLSession = AppNetwork.session
    ) {
        self.configuration = configuration
        self.requestExecutor = requestExecutor
        self.networkSession = networkSession
        self.homeSnapshotStore = homeSnapshotStore
        self.widgetSnapshotStore = widgetSnapshotStore
        currentUserID = session.user.id
        authenticatedUserFallbackName = Self.fallbackName(for: session.user.email)
        canManageSessions = session.user.canManageSessions
        isAdmin = session.user.isAdmin
        client = SupabaseDataClient(
            configuration: configuration,
            accessToken: session.accessToken,
            session: networkSession,
            requestExecutor: requestExecutor
        )
        apiClient = GweiloAPIClient(
            configuration: configuration,
            accessToken: session.accessToken,
            session: networkSession,
            requestExecutor: requestExecutor
        )
        missionsClient = RivalryMissionsClient(
            configuration: configuration,
            accessToken: session.accessToken,
            session: networkSession,
            requestExecutor: requestExecutor
        )
        registerWatchSessionCreationHandler()

        if let snapshot = homeSnapshotStore.load(for: session.user.id) {
            topThreeSinglesPlayers = snapshot.topThreeSinglesPlayers
            sessions = snapshot.sessions ?? []
            singlesRankings = snapshot.singlesRankings ?? []
            hasLoadedRankings = snapshot.singlesRankings != nil || !snapshot.topThreeSinglesPlayers.isEmpty
            hasLoadedSessions = snapshot.sessions != nil
            currentUserEloHistory = snapshot.currentUserEloHistory?.homeWindow
            doublesPlayerRankings = snapshot.doublesPlayerRankings ?? []
            doublesTeamRankings = snapshot.doublesTeamRankings ?? []
            rankingEligibility = snapshot.rankingEligibility ?? .fallback
            cachedAvailableSessionPlayers =
                snapshot.availableSessionPlayers ?? []
            hasLoadedAvailableSessionPlayers =
                snapshot.availableSessionPlayers != nil
            missionSnapshot = snapshot.missionSnapshot
            hasLoadedMissions = snapshot.missionLoadedAt != nil
                || snapshot.missionSnapshot != nil
            homeLatestSessionDelta =
                snapshot.currentUserLatestSessionDelta
            homeLatestSessionFormScore = snapshot.currentUserLatestFormScore
            homeCurrentUserFirstName = snapshot.currentUserFirstName
            homeCurrentUserVocativeName = snapshot.currentUserVocativeName
            lastSuccessfulLoadAt = snapshot.primaryLoadedAt
            lastMissionLoadAt = snapshot.missionLoadedAt
                ?? (snapshot.missionSnapshot == nil ? nil : snapshot.savedAt)
            hasLoaded = true
        }
    }

    func updateSession(_ session: AuthSession) {
        guard session.user.id == currentUserID else { return }
        let permissionsChanged = canManageSessions != session.user.canManageSessions || isAdmin != session.user.isAdmin
        authenticatedUserFallbackName = Self.fallbackName(for: session.user.email)
        canManageSessions = session.user.canManageSessions
        isAdmin = session.user.isAdmin
        if permissionsChanged {
            cachedAvailableSessionPlayers = []
            hasLoadedAvailableSessionPlayers = false
            cachedCalculatorPlayers = []
            hasLoadedCalculatorPlayers = false
            availablePlayersRequest?.cancel()
            availablePlayersRequest = nil
        }
        client = SupabaseDataClient(
            configuration: configuration,
            accessToken: session.accessToken,
            session: networkSession,
            requestExecutor: requestExecutor
        )
        apiClient = GweiloAPIClient(
            configuration: configuration,
            accessToken: session.accessToken,
            session: networkSession,
            requestExecutor: requestExecutor
        )
        missionsClient = RivalryMissionsClient(
            configuration: configuration,
            accessToken: session.accessToken,
            session: networkSession,
            requestExecutor: requestExecutor
        )
        // Token rotation is not an account change: keep valid data and requests.
    }

    func deactivate() {
        isActiveStore = false
        sessionDetailRequests.values.forEach { $0.cancel() }
        availablePlayersRequest?.cancel()
        currentUserHistoryRequest?.cancel()
        postRoundSubmissionRefreshTasks.values.forEach { $0.cancel() }
        postRoundSubmissionRefreshTasks.removeAll()
    }

    var activeSession: SessionSummary? {
        sessions.first { $0.status == .active }
    }

    var canStartNewSession: Bool {
        hasCheckedActiveSession
            && canManageSessions
            && activeSession == nil
            && clubActiveSessionID == nil
    }

    var recentCompletedSessions: [SessionSummary] {
        Array(
            sessions.lazy
                .filter { $0.status == .completed }
                .prefix(3)
        )
    }

    var currentUserLatestSessionDelta: Double? {
        homeLatestSessionDelta
    }

    var currentUserLatestSessionFormScore: Double? {
        homeLatestSessionFormScore
    }

    var currentUserFirstName: String {
        let displayName = homeCurrentUserFirstName ??
            singlesRankings.first { $0.id == currentUserID }?.name ??
            doublesPlayerRankings.first { $0.id == currentUserID }?.name ??
            authenticatedUserFallbackName

        return displayName
            .split(whereSeparator: \.isWhitespace)
            .first
            .map(String.init) ?? "Igrač"
    }

    var currentUserGreetingName: String {
        let vocativeName = homeCurrentUserVocativeName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let vocativeName, !vocativeName.isEmpty else {
            return currentUserFirstName
        }
        return vocativeName
    }

    private static func fallbackName(for email: String?) -> String {
        guard
            let localPart = email?.split(separator: "@").first,
            let firstComponent = localPart.split(whereSeparator: {
                $0 == "." || $0 == "_" || $0 == "-"
            }).first,
            !firstComponent.isEmpty
        else {
            return "Igrač"
        }

        return String(firstComponent).capitalized
    }

    func rankings(for category: RankingCategory) -> [RankingEntry] {
        switch category {
        case .singles: singlesRankings
        case .doublesPlayers: doublesPlayerRankings
        case .doublesTeams: doublesTeamRankings
        }
    }

    func sessionDetail(
        for session: SessionSummary,
        forceRefresh: Bool = false
    ) async throws -> SessionDetail {
        if !forceRefresh,
           let detail = sessionDetailCache.freshValue(for: session.id) {
            return detail
        }
        if let request = sessionDetailRequests[session.id] {
            return try await request.value
        }

        let client = client
        let request = Task {
            try await client.fetchSessionDetail(session: session)
        }
        sessionDetailRequests[session.id] = request
        defer { sessionDetailRequests[session.id] = nil }
        let detail = try await request.value
        sessionDetailCache.insert(detail, for: session.id)
        return detail
    }

    func submitRound(
        sessionID: UUID,
        roundNumber: Int,
        scores: [RoundMatchScoreSubmission]
    ) async throws -> RoundSubmissionResult {
        do {
            let result = try await apiClient.submitRound(
                sessionID: sessionID,
                roundNumber: roundNumber,
                scores: scores
            )
            sessionDetailCache.removeValue(for: sessionID)
            invalidateProfileCaches()
            schedulePostRoundSubmissionRefresh(sessionID: sessionID)
            return result
        } catch let error as BackendAPIError where error.isSessionNotFound {
            sessions.removeAll { $0.id == sessionID }
            if clubActiveSessionID == sessionID {
                clubActiveSessionID = nil
            }
            await load(forceRefresh: true)
            errorMessage = error.localizedDescription
            throw error
        } catch {
            throw error
        }
    }

    private func schedulePostRoundSubmissionRefresh(sessionID: UUID) {
        let refreshID = UUID()
        postRoundSubmissionRefreshTasks[refreshID] = Task { [weak self] in
            guard let self else { return }
            defer { self.postRoundSubmissionRefreshTasks[refreshID] = nil }

            async let homeRefresh: Void = self.load(forceRefresh: true)
            async let missionsRefresh: Void = self.loadMissions(
                forceRefresh: true
            )
            _ = await (homeRefresh, missionsRefresh)

            guard self.isActiveStore, !Task.isCancelled else { return }
            if self.sessions.contains(where: {
                $0.id == sessionID && $0.status == .completed
            }) {
                self.clubActiveSessionID = nil
                self.hasCheckedActiveSession = true
            }
        }
    }

    func editMatchResult(
        sessionID: UUID,
        matchID: UUID,
        teamOneScore: Int,
        teamTwoScore: Int,
        reason: String?
    ) async throws -> MatchResultEditResult {
        guard isAdmin else {
            throw BackendAPIError.rejected(
                "Samo administrator može da menja sačuvane rezultate."
            )
        }

        let result = try await apiClient.editMatchResult(
            sessionID: sessionID,
            matchID: matchID,
            teamOneScore: teamOneScore,
            teamTwoScore: teamTwoScore,
            reason: reason
        )
        sessionDetailCache.removeValue(for: sessionID)
        invalidateProfileCaches()
        await load(forceRefresh: true)
        await loadMissions(forceRefresh: true)
        return result
    }

    func cachedPlayerEloHistory(for playerID: UUID) -> PlayerEloHistory? {
        playerHistoryCache.cachedValue(for: playerID)
    }

    func playerEloHistory(
        for playerID: UUID,
        forceRefresh: Bool = false
    ) async throws -> PlayerEloHistory {
        if !forceRefresh,
           let cached = playerHistoryCache.freshValue(for: playerID) {
            return cached
        }
        let history = try await apiClient.fetchPlayerEloHistory(playerID: playerID)
        playerHistoryCache.insert(history, for: playerID)
        return history
    }

    func cachedHeadToHead(for playerID: UUID) -> PlayerHeadToHead? {
        headToHeadCache.cachedValue(for: playerID)
    }

    func headToHead(
        for playerID: UUID,
        forceRefresh: Bool = false
    ) async throws -> PlayerHeadToHead {
        if !forceRefresh,
           let cached = headToHeadCache.freshValue(for: playerID) {
            return cached
        }
        let comparison = try await apiClient.fetchHeadToHead(
            playerID: playerID,
            opponentID: currentUserID
        )
        headToHeadCache.insert(comparison, for: playerID)
        return comparison
    }

    func cachedDoublesTeamProfile(for teamID: UUID) -> DoublesTeamProfile? {
        doublesProfileCache.cachedValue(for: teamID)
    }

    func doublesTeamProfile(
        for teamID: UUID,
        forceRefresh: Bool = false
    ) async throws -> DoublesTeamProfile {
        if !forceRefresh,
           let cached = doublesProfileCache.freshValue(for: teamID) {
            return cached
        }
        let profile = try await apiClient.fetchDoublesTeamProfile(teamID: teamID)
        doublesProfileCache.insert(profile, for: teamID)
        return profile
    }

    func cachedDoublesTeamEloHistory(for teamID: UUID) -> PlayerEloHistory? {
        doublesHistoryCache.cachedValue(for: teamID)
    }

    func doublesTeamEloHistory(
        for teamID: UUID,
        forceRefresh: Bool = false
    ) async throws -> PlayerEloHistory {
        if !forceRefresh,
           let cached = doublesHistoryCache.freshValue(for: teamID) {
            return cached
        }
        let history = try await apiClient.fetchDoublesTeamEloHistory(teamID: teamID)
        doublesHistoryCache.insert(history, for: teamID)
        return history
    }

    func availableSessionPlayers(
        forceRefresh: Bool = false
    ) async throws -> [SessionCreationPlayer] {
        if hasLoadedAvailableSessionPlayers, !forceRefresh {
            return cachedAvailableSessionPlayers
        }
        if let availablePlayersRequest {
            return try await availablePlayersRequest.value
        }

        let apiClient = apiClient
        let request = Task {
            let players = try await apiClient.fetchAvailableSessionPlayers()
            return prepareAvailableSessionPlayers(players)
        }
        availablePlayersRequest = request
        defer { availablePlayersRequest = nil }
        let preparedPlayers = try await request.value
        cachedAvailableSessionPlayers = preparedPlayers
        hasLoadedAvailableSessionPlayers = true
        return preparedPlayers
    }

    func calculatorPlayers(
        forceRefresh: Bool = false
    ) async throws -> [EloCalculatorPlayer] {
        if hasLoadedCalculatorPlayers, !forceRefresh {
            return cachedCalculatorPlayers
        }

        let players = try await apiClient.fetchCalculatorPlayers()
        cachedCalculatorPlayers = players.sorted {
            if $0.elo != $1.elo {
                return $0.elo > $1.elo
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name)
                == .orderedAscending
        }
        hasLoadedCalculatorPlayers = true
        return cachedCalculatorPlayers
    }

    func loadMissions(forceRefresh: Bool = false) async {
        guard !isMissionsLoading else { return }
        let hasFreshSnapshot = lastMissionLoadAt.map {
            Date.now.timeIntervalSince($0) < Self.missionRefreshLifetime
        } ?? false
        guard forceRefresh || !hasLoadedMissions || !hasFreshSnapshot else {
            return
        }

        isMissionsLoading = true
        missionsErrorMessage = nil
        defer {
            isMissionsLoading = false
            hasLoadedMissions = true
        }

        do {
            let snapshot = try await missionsClient.playerSnapshot()
            try Task.checkCancellation()
            missionSnapshot = snapshot
            lastMissionLoadAt = .now
            saveHomeSnapshotIfPossible()
        } catch {
            if !Task.isCancelled { missionsErrorMessage = AppNetwork.message(for: error) }
        }
    }

    func loadHome(forceRefresh: Bool = false) async {
        snapshotBatchDepth += 1
        async let missions: Void = loadMissions(forceRefresh: forceRefresh)
        async let currentUserHistory: PlayerEloHistory? =
            refreshCurrentUserEloHistory(forceRefresh: forceRefresh)
        await load(forceRefresh: forceRefresh, includeDoubles: false)
        if !Task.isCancelled { hasCompletedInitialHomeLoad = true }
        _ = await (missions, currentUserHistory)
        await finishSnapshotBatch()
    }

    private func prepareAvailableSessionPlayers(
        _ players: [SessionCreationPlayer]
    ) -> [SessionCreationPlayer] {
        let rankingByPlayerID = Dictionary(
            uniqueKeysWithValues: singlesRankings.map { ($0.id, $0) }
        )
        return players
            .map {
                SessionCreationPlayer(
                    id: $0.id,
                    name: $0.name,
                    avatarURL: $0.avatarURL,
                    elo: rankingByPlayerID[$0.id]?.elo
                )
            }
            .sorted {
                let leftMatches = rankingByPlayerID[$0.id]?.matches ?? 0
                let rightMatches = rankingByPlayerID[$1.id]?.matches ?? 0
                if leftMatches != rightMatches {
                    return leftMatches > rightMatches
                }
                return $0.name.localizedCaseInsensitiveCompare($1.name)
                    == .orderedAscending
            }
    }

    func previewSession(
        players: [SessionCreationPlayer],
        format: FourPlayerSessionFormat
    ) async throws -> SessionSchedulePreview {
        try await apiClient.previewSession(players: players, format: format)
    }

    func prepareSessionPreview(
        from draft: SessionCreationDraft,
        currentPreview: SessionSchedulePreview? = nil,
        randomizing: Bool = false
    ) async throws -> SessionSchedulePreview {
        guard draft.canPreview else {
            throw BackendAPIError.rejected(
                "Izaberi tačan broj igrača pre pravljenja rasporeda."
            )
        }

        if randomizing,
           let currentPreview,
           draft.keepsMixedScheduleOrder {
            return SessionScheduleRandomizer.preservingFixedTeams(
                in: currentPreview
            )
        }

        let requestedPlayers = draft.keepsMixedScheduleOrder
            ? draft.selectedPlayers
            : draft.selectedPlayers.shuffled()
        let serverPreview = try await previewSession(
            players: requestedPlayers,
            format: draft.selectedFormat
        )
        return draft.keepsMixedScheduleOrder
            ? SessionScheduleRandomizer.preservingFixedTeams(
                in: serverPreview
            )
            : serverPreview
    }

    func createSession(
        from draft: SessionCreationDraft,
        preview: SessionSchedulePreview
    ) async throws -> SessionSummary {
        let result = try await apiClient.createSession(
            from: draft,
            preview: preview
        )
        locallyStartedSessionID = result.sessionId
        clubActiveSessionID = result.sessionId
        let createdRounds = result.rounds.isEmpty
            ? preview.rounds
            : result.rounds
        if let activeSession = makeWatchActiveSession(
            sessionID: result.sessionId,
            rounds: createdRounds
        ) {
            syncWatchActiveSession(activeSession)
        }
        IPhoneWorkoutLaunchService.shared.requestWorkoutPromptOnWatch()
        await load(forceRefresh: true)
        return sessions.first { $0.id == result.sessionId }
            ?? result.makeSummary(for: draft)
    }

    private func registerWatchSessionCreationHandler() {
        IPhoneWatchSyncService.shared.registerSessionCreationHandler {
            [weak self] request in
            guard let self, self.isActiveStore else {
                return .failure(
                    requestID: request.id,
                    message: "Otvori Gweilo na iPhone-u i pokušaj ponovo."
                )
            }
            return await self.handleWatchSessionCreationRequest(request)
        }
    }

    private func handleWatchSessionCreationRequest(
        _ request: GweiloWatchSessionRequest
    ) async -> GweiloWatchSessionResponse {
        guard canManageSessions else {
                return .failure(
                    requestID: request.id,
                    message: "Nemaš dozvolu da upravljaš terminima."
                )
        }

        do {
            switch request.command {
            case .loadPlayers:
                guard activeSession == nil, clubActiveSessionID == nil else {
                    throw BackendAPIError.rejected("Termin je već aktivan.")
                }
                let players = try await availableSessionPlayers()
                return .success(
                    requestID: request.id,
                    payload: .players(players)
                )

            case let .preview(draft, currentPreview, randomizing):
                guard activeSession == nil, clubActiveSessionID == nil else {
                    throw BackendAPIError.rejected("Termin je već aktivan.")
                }
                let preview = try await prepareSessionPreview(
                    from: draft,
                    currentPreview: currentPreview,
                    randomizing: randomizing
                )
                return .success(
                    requestID: request.id,
                    payload: .preview(preview)
                )

            case let .create(draft, preview):
                guard activeSession == nil, clubActiveSessionID == nil else {
                    throw BackendAPIError.rejected("Termin je već aktivan.")
                }
                let session = try await createSession(
                    from: draft,
                    preview: preview
                )
                return .success(
                    requestID: request.id,
                    payload: .created(sessionID: session.id)
                )

            case let .submitRound(sessionID, roundNumber, scores):
                guard activeSession?.id == sessionID
                    || clubActiveSessionID == sessionID else {
                    throw BackendAPIError.rejected("Termin više nije aktivan.")
                }
                guard !scores.isEmpty else {
                    throw BackendAPIError.rejected("Unesi rezultate mečeva.")
                }
                _ = try await submitRound(
                    sessionID: sessionID,
                    roundNumber: roundNumber,
                    scores: scores
                )
                return .success(
                    requestID: request.id,
                    payload: .roundSubmitted(roundNumber: roundNumber)
                )
            }
        } catch {
            return .failure(
                requestID: request.id,
                message: error.localizedDescription
            )
        }
    }

    func cancelSession(sessionID: UUID) async throws {
        try await apiClient.cancelSession(sessionID: sessionID)
        sessionDetailCache.removeValue(for: sessionID)
        locallyStartedSessionID = nil
        clubActiveSessionID = nil
        invalidateProfileCaches()
        await load(forceRefresh: true)
    }

    func forceCloseSession(sessionID: UUID) async throws {
        try await apiClient.forceCloseSession(sessionID: sessionID)
        sessionDetailCache.removeValue(for: sessionID)
        locallyStartedSessionID = nil
        clubActiveSessionID = nil
        invalidateProfileCaches()
        await load(forceRefresh: true)
        await loadMissions(forceRefresh: true)
    }

    func load(forceRefresh: Bool = false, includeDoubles: Bool = true) async {
        guard isActiveStore, !Task.isCancelled else { return }
        let hasFreshPrimaryData = lastSuccessfulLoadAt.map {
            Date.now.timeIntervalSince($0) < Self.primaryRefreshLifetime
        } ?? false
        if !forceRefresh,
           hasLoaded,
           hasFreshPrimaryData,
           (!includeDoubles || lastFullRankingsLoadAt.map { Date.now.timeIntervalSince($0) < Self.primaryRefreshLifetime } == true),
           hasCheckedActiveSession {
            return
        }

        if isLoading {
            needsFollowupRefresh = needsFollowupRefresh
                || (forceRefresh && !isCurrentLoadForced)
                || (includeDoubles && !isCurrentLoadIncludingDoubles)
            needsFullRankings = needsFullRankings || includeDoubles
            await withCheckedContinuation { continuation in
                loadWaiters.append(continuation)
            }
            return
        }

        snapshotBatchDepth += 1
        var nextLoadIsForced = forceRefresh
        var nextLoadIncludesDoubles = includeDoubles
        repeat {
            isCurrentLoadForced = nextLoadIsForced
            isCurrentLoadIncludingDoubles = nextLoadIncludesDoubles
            needsFullRankings = false
            needsFollowupRefresh = false
            isLoading = true
            await performPrimaryLoad(includeDoubles: nextLoadIncludesDoubles)
            isLoading = false
            hasLoaded = true
            nextLoadIsForced = needsFollowupRefresh
            nextLoadIncludesDoubles = needsFullRankings
        } while needsFollowupRefresh && !Task.isCancelled
        isCurrentLoadForced = false

        let waiters = loadWaiters
        loadWaiters.removeAll(keepingCapacity: true)
        waiters.forEach { $0.resume() }

        if !Task.isCancelled { await refreshAuxiliaryData() }
        await finishSnapshotBatch()
    }

    private func performPrimaryLoad(includeDoubles: Bool) async {
        errorMessage = nil
        // Each section publishes as soon as its own response arrives.
        async let loadedSessions = refreshHomeSessions()
        async let loadedRankings = refreshHomeRankings(includeDoubles: includeDoubles)
        async let loadedActive = refreshHomeActiveSession()
        async let loadedGreeting: Void = refreshHomeGreeting()
        let (sessionsOK, rankingsOK, activeOK, _) = await
            (loadedSessions, loadedRankings, loadedActive, loadedGreeting)
        guard !Task.isCancelled else { return }
        if activeOK {
            // The dedicated check is authoritative, including a confirmed nil.
            // An older list response must not resurrect a removed session.
            let confirmedID = clubActiveSessionID
            sessions.removeAll { $0.status == .active && $0.id != confirmedID }
            if confirmedID == nil { locallyStartedSessionID = nil }
            await SessionLiveActivityManager.shared.reconcileActiveSession(confirmedID)
        }
        if sessionsOK && rankingsOK && activeOK { lastSuccessfulLoadAt = .now }
        errorMessage = errorMessage ?? sessionsErrorMessage ?? rankingsErrorMessage
        saveHomeSnapshotIfPossible()
    }

    private func refreshHomeSessions() async -> Bool {
        isSessionsLoading = true
        sessionsErrorMessage = nil
        defer { isSessionsLoading = false }
        do {
            archiveRevision += 1
            var fetched: [SessionSummary] = []
            var more = false
            while fetched.count < archiveDepth {
                let limit = min(99, archiveDepth - fetched.count)
                let page = try await client.fetchSessions(limit: limit + 1, offset: fetched.count)
                try Task.checkCancellation()
                guard isActiveStore else { return false }
                fetched += page.prefix(limit)
                more = page.count > limit
                if !more { break }
            }
            hasMoreSessions = more
            sessions = fetched
            hasLoadedSessions = true
            saveHomeSnapshotIfPossible()
            return true
        } catch {
            if !Task.isCancelled { sessionsErrorMessage = AppNetwork.message(for: error) }
            return false
        }
    }

    private func refreshHomeRankings(includeDoubles: Bool) async -> Bool {
        isRankingsLoading = true
        rankingsErrorMessage = nil
        defer { isRankingsLoading = false }
        do {
            let rankings = try await apiClient.fetchRankings(singlesOnly: !includeDoubles)
            try Task.checkCancellation()
            singlesRankings = rankings.singles
            if includeDoubles {
                doublesPlayerRankings = rankings.doublesPlayers
                doublesTeamRankings = rankings.doublesTeams
                lastFullRankingsLoadAt = .now
            }
            rankingEligibility = rankings.eligibility
            topThreeSinglesPlayers = Array(rankings.singles.prefix(3))
            hasLoadedRankings = true
            if let currentUser = rankings.singles.first(where: { $0.id == currentUserID }) {
                homeLatestSessionDelta = currentUser.recentForm.last
                homeLatestSessionFormScore = currentUser.resolvedRecentFormScores.last
                homeCurrentUserFirstName = currentUser.name
                    .split(whereSeparator: \.isWhitespace).first.map(String.init)
            }
            saveHomeSnapshotIfPossible()
            return true
        } catch {
            if !Task.isCancelled { rankingsErrorMessage = AppNetwork.message(for: error) }
            return false
        }
    }

    private func refreshHomeActiveSession() async -> Bool {
        let localSessionAtRequestStart = locallyStartedSessionID
        do {
            let activeID = try await apiClient.fetchActiveSessionID()
            try Task.checkCancellation()
            // Do not overwrite a session created while this request was in flight.
            guard locallyStartedSessionID == localSessionAtRequestStart else { return false }
            clubActiveSessionID = activeID
            hasCheckedActiveSession = true
            if locallyStartedSessionID == activeID { locallyStartedSessionID = nil }
            return true
        } catch {
            if !Task.isCancelled {
                hasCheckedActiveSession = false
                errorMessage = AppNetwork.message(for: error)
            }
            return false
        }
    }

    private func refreshHomeGreeting() async {
        do {
            let name = try await client.fetchVocativeName(userID: currentUserID)
            try Task.checkCancellation()
            homeCurrentUserVocativeName = name
        } catch { /* The local first name is a valid fallback. */ }
    }

    private func refreshAuxiliaryData() async {
        guard isActiveStore, !Task.isCancelled, !isRefreshingAuxiliaryData else { return }
        isRefreshingAuxiliaryData = true
        defer { isRefreshingAuxiliaryData = false }

        async let sessionPlayersRequest: [SessionCreationPlayer]? = canManageSessions
            ? try? availableSessionPlayers() : nil
        async let widgetHistoryRequest: PlayerEloHistory? =
            refreshCurrentUserEloHistory()

        var widgetActiveSession = widgetSnapshotStore.load()?.activeSession
        if let activeSessionID = clubActiveSessionID,
           let activeSummary = sessions.first(where: {
               $0.id == activeSessionID
           }),
           let detail = try? await sessionDetail(for: activeSummary) {
            widgetActiveSession = makeWatchActiveSession(from: detail)
        } else if clubActiveSessionID == nil {
            widgetActiveSession = nil
        }

        // availableSessionPlayers updates the cache on success. Preserve offline
        // data after a failed request and skip the moderator endpoint for players.
        if await sessionPlayersRequest != nil { saveHomeSnapshotIfPossible() }

        let widgetHistory = await widgetHistoryRequest

        saveWidgetSnapshot(
            history: widgetHistory,
            activeSession: widgetActiveSession
        )
    }

    private func refreshCurrentUserEloHistory(forceRefresh: Bool = false) async -> PlayerEloHistory? {
        if !forceRefresh, let date = homeHistoryLoadedAt, Date.now.timeIntervalSince(date) < Self.profileCacheLifetime {
            return currentUserEloHistory
        }
        if let currentUserHistoryRequest {
            return try? await currentUserHistoryRequest.value
        }

        let apiClient = apiClient
        let currentUserID = currentUserID
        let request = Task {
            try await apiClient.fetchPlayerEloHistory(playerID: currentUserID, homeTrend: true)
        }
        currentUserHistoryRequest = request
        defer { currentUserHistoryRequest = nil }

        do {
            let history = try await request.value
            try Task.checkCancellation()
            homeHistoryLoadedAt = .now
            applyCurrentUserEloHistory(history)
            return history
        } catch {
            return currentUserEloHistory
        }
    }

    private func applyCurrentUserEloHistory(_ history: PlayerEloHistory) {
        let performance = HomeLatestSessionPerformance.resolve(
            cachedDelta: homeLatestSessionDelta,
            cachedFormScore: homeLatestSessionFormScore,
            history: history
        )
        currentUserEloHistory = history
        homeLatestSessionDelta = performance.delta
        homeLatestSessionFormScore = performance.formScore
        saveHomeSnapshotIfPossible()
    }

    private func invalidateProfileCaches() {
        homeHistoryLoadedAt = nil
        playerHistoryCache.removeAll()
        headToHeadCache.removeAll()
        doublesProfileCache.removeAll()
        doublesHistoryCache.removeAll()
    }

    private func finishSnapshotBatch() async {
        snapshotBatchDepth -= 1
        guard snapshotBatchDepth == 0, snapshotDirty else { return }
        saveHomeSnapshotIfPossible()
        await homeSnapshotStore.finishWrites()
    }

    private func saveHomeSnapshotIfPossible() {
        guard isActiveStore else { return }
        guard hasLoadedRankings || hasLoadedSessions || missionSnapshot != nil else { return }
        snapshotDirty = snapshotBatchDepth > 0
        guard !snapshotDirty else { return }
        homeSnapshotStore.enqueue(
            HomeDashboardSnapshot(
                topThreeSinglesPlayers: topThreeSinglesPlayers,
                currentUserLatestSessionDelta: homeLatestSessionDelta,
                currentUserLatestFormScore: homeLatestSessionFormScore,
                currentUserFirstName:
                    homeCurrentUserFirstName ?? currentUserFirstName,
                savedAt: .now,
                currentUserVocativeName: homeCurrentUserVocativeName,
                sessions: hasLoadedSessions ? Array(sessions.prefix(30)) : nil,
                singlesRankings: hasLoadedRankings ? singlesRankings : nil,
                doublesPlayerRankings: doublesPlayerRankings,
                doublesTeamRankings: doublesTeamRankings,
                rankingEligibility: rankingEligibility,
                availableSessionPlayers: hasLoadedAvailableSessionPlayers
                    ? cachedAvailableSessionPlayers
                    : nil,
                missionSnapshot: missionSnapshot,
                primaryLoadedAt: lastSuccessfulLoadAt,
                missionLoadedAt: lastMissionLoadAt,
                currentUserEloHistory: currentUserEloHistory?.homeWindow
            ),
            for: currentUserID
        )
    }

    func syncWatchActiveSession(detail: SessionDetail) {
        guard detail.session.id == clubActiveSessionID else { return }

        guard let activeSession = makeWatchActiveSession(from: detail) else {
            return
        }
        syncWatchActiveSession(activeSession)
    }

    private func syncWatchActiveSession(
        _ activeSession: GweiloWatchActiveSession
    ) {

        let existing = widgetSnapshotStore.load()
        let snapshot = GweiloWidgetSnapshot(
            savedAt: .now,
            player: existing?.player,
            standings: existing?.standings ?? [],
            activeSessionID: activeSession.id,
            activeSession: activeSession,
            canManageSessions: canManageSessions
        )
        persistWidgetSnapshot(snapshot)
    }

    private func saveWidgetSnapshot(
        history: PlayerEloHistory?,
        activeSession: GweiloWatchActiveSession?
    ) {
        guard !singlesRankings.isEmpty else { return }

        let standings = singlesRankings.prefix(5).enumerated().map {
            index,
            entry in
            GweiloWidgetStanding(
                rank: index + 1,
                name: entry.name,
                elo: entry.elo,
                recentForm: entry.recentForm.suffix(5).map {
                    Int($0.rounded())
                },
                recentFormScores: Array(
                    entry.resolvedRecentFormScores.suffix(5)
                ),
                isCurrentUser: entry.id == currentUserID
            )
        }

        let currentPlayer = singlesRankings.enumerated().first {
            $0.element.id == currentUserID
        }.map { index, entry in
            GweiloWidgetPlayer(
                name: entry.name,
                elo: entry.elo,
                rank: index + 1,
                recentForm: entry.recentForm.suffix(7).map {
                    Int($0.rounded())
                },
                recentFormScores: Array(
                    entry.resolvedRecentFormScores.suffix(7)
                ),
                recentMatches: Array(
                    (history?.points ?? [])
                        .filter { $0.match > 0 }
                        .suffix(3)
                        .reversed()
                ).map {
                    GweiloWidgetMatch(
                        opponent: $0.opponent ?? "Nepoznat protivnik",
                        score: $0.formattedScore,
                        eloDelta: $0.delta.map { Int($0.rounded()) },
                        outcome: $0.resolvedOutcome?.rawValue
                    )
                },
                recentElo: Array(
                    (history?.points ?? [])
                        .filter { $0.match > 0 }
                        .suffix(7)
                ).map { Int($0.elo.rounded()) },
                eloHistory: history?.widgetElo ?? (history?.points ?? [])
                    .filter { $0.match > 0 }
                    .suffix(80)
                    .map {
                        GweiloWidgetEloPoint(
                            elo: Int($0.elo.rounded()),
                            delta: $0.delta.map { Int($0.rounded()) }
                        )
                    }
            )
        }

        let snapshot = GweiloWidgetSnapshot(
            savedAt: .now,
            player: currentPlayer,
            standings: standings,
            activeSessionID: clubActiveSessionID,
            activeSession: activeSession,
            canManageSessions: canManageSessions
        )
        persistWidgetSnapshot(snapshot)
    }

    private func persistWidgetSnapshot(_ snapshot: GweiloWidgetSnapshot) {
        guard isActiveStore else { return }
        if let existing = widgetSnapshotStore.load(),
           existing.hasSameContent(as: snapshot) {
            return
        }
        widgetSnapshotStore.save(snapshot)
        IPhoneWatchSyncService.shared.send(snapshot)
        WidgetCenter.shared.reloadTimelines(
            ofKind: GweiloWidgetSnapshot.widgetKind
        )
    }

    private func makeWatchActiveSession(
        from detail: SessionDetail
    ) -> GweiloWatchActiveSession? {
        guard detail.session.status == .active else { return nil }

        let pendingMatches = detail.rounds
            .flatMap(\.matches)
            .filter { !$0.isCompleted }
            .sorted {
                if $0.roundNumber != $1.roundNumber {
                    return $0.roundNumber < $1.roundNumber
                }
                return $0.order < $1.order
            }
        guard let firstPendingMatch = pendingMatches.first else { return nil }

        let currentRound = detail.session.currentRound
            ?? firstPendingMatch.roundNumber
        let nextRound = pendingMatches
            .map(\.roundNumber)
            .first { $0 > currentRound }
        let playingNow = pendingMatches.filter {
            $0.roundNumber == currentRound
        }
        let upNext = nextRound.map { round in
            pendingMatches.filter { $0.roundNumber == round }
        } ?? []

        return GweiloWatchActiveSession(
            id: detail.session.id,
            currentRound: currentRound,
            nextRound: nextRound,
            playingNow: playingNow.map {
                makeWatchMatchup(from: $0, detail: detail)
            },
            upNext: upNext.map {
                makeWatchMatchup(from: $0, detail: detail)
            }
        )
    }

    private func makeWatchActiveSession(
        sessionID: UUID,
        rounds: [SessionScheduleRound]
    ) -> GweiloWatchActiveSession? {
        let sortedRounds = rounds.sorted {
            $0.roundNumber < $1.roundNumber
        }
        guard let currentRound = sortedRounds.first else { return nil }
        let nextRound = sortedRounds.dropFirst().first

        func watchMatchups(
            in round: SessionScheduleRound
        ) -> [GweiloWatchMatchup] {
            round.matches.map { match in
                let sideSize = match.type == .doubles ? 2 : 1

                func players(
                    _ values: ArraySlice<SessionCreationPlayer>
                ) -> [GweiloWatchSessionPlayer] {
                    values.map { player in
                        GweiloWatchSessionPlayer(
                            id: player.id,
                            name: player.name,
                            avatarURL: player.avatarURL?.absoluteString
                        )
                    }
                }

                return GweiloWatchMatchup(
                    id: UUID(),
                    leftPlayers: players(match.players.prefix(sideSize)),
                    rightPlayers: players(
                        match.players.dropFirst(sideSize).prefix(sideSize)
                    )
                )
            }
        }

        return GweiloWatchActiveSession(
            id: sessionID,
            currentRound: currentRound.roundNumber,
            nextRound: nextRound?.roundNumber,
            playingNow: watchMatchups(in: currentRound),
            upNext: nextRound.map(watchMatchups(in:)) ?? []
        )
    }

    private func makeWatchMatchup(
        from match: SessionMatch,
        detail: SessionDetail
    ) -> GweiloWatchMatchup {
        let sideSize = match.type == .doubles ? 2 : 1
        let leftIDs = match.playerIDs.prefix(sideSize)
        let rightIDs = match.playerIDs.dropFirst(sideSize).prefix(sideSize)

        func watchPlayers(
            _ playerIDs: some Sequence<UUID>
        ) -> [GweiloWatchSessionPlayer] {
            playerIDs.map { playerID in
                let participant = detail.participant(for: playerID)
                return GweiloWatchSessionPlayer(
                    id: playerID,
                    name: participant?.name ?? "Unknown player",
                    avatarURL: participant?.avatarURL?.absoluteString
                )
            }
        }

        return GweiloWatchMatchup(
            id: match.id,
            leftPlayers: watchPlayers(leftIDs),
            rightPlayers: watchPlayers(rightIDs)
        )
    }
}

#if DEBUG
extension AppDataStore {
    func seedRankingsPreview(
        singles: [RankingEntry],
        doublesPlayers: [RankingEntry],
        doublesTeams: [RankingEntry]
    ) {
        singlesRankings = singles
        doublesPlayerRankings = doublesPlayers
        doublesTeamRankings = doublesTeams
        topThreeSinglesPlayers = Array(singles.prefix(3))
        hasLoadedRankings = true
        if let currentUser = singles.first(
            where: { $0.id == currentUserID }
        ) {
            homeLatestSessionDelta = currentUser.recentForm.last
            homeLatestSessionFormScore =
                currentUser.resolvedRecentFormScores.last
            homeCurrentUserFirstName = currentUser.name
                .split(whereSeparator: \.isWhitespace)
                .first
                .map(String.init)
        }
        hasLoaded = true
    }
}
#endif
