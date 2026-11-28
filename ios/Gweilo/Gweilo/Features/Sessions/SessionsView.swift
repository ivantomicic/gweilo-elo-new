import SwiftUI

struct SessionsView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.isActiveAppTab) private var isActiveAppTab

    let dataStore: AppDataStore
    let requestedSessionID: UUID?
    let didOpenRequestedSession: (UUID) -> Void
    @Binding var activeSessionDetailIsPresented: Bool
    @State private var linkedSummary: SessionSummary?
    @State private var linkFailed = false
    @State private var selectedSessionID: UUID?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var preferredCompactColumn: NavigationSplitViewColumn = .sidebar

    init(
        dataStore: AppDataStore,
        requestedSessionID: UUID? = nil,
        activeSessionDetailIsPresented: Binding<Bool> = .constant(false),
        didOpenRequestedSession: @escaping (UUID) -> Void = { _ in }
    ) {
        self.dataStore = dataStore
        self.requestedSessionID = requestedSessionID
        self._activeSessionDetailIsPresented =
            activeSessionDetailIsPresented
        self.didOpenRequestedSession = didOpenRequestedSession
    }

    private var selectedSession: SessionSummary? {
        dataStore.sessions.first { $0.id == selectedSessionID } ?? (linkedSummary?.id == selectedSessionID ? linkedSummary : nil)
    }

    private var isShowingActiveSession: Bool {
        isActiveAppTab
            && selectedSessionID != nil
            && selectedSessionID == dataStore.activeSession?.id
            && (horizontalSizeClass == .regular || preferredCompactColumn == .detail)
    }

    var body: some View {
        NavigationSplitView(
            columnVisibility: $columnVisibility,
            preferredCompactColumn: $preferredCompactColumn
        ) {
            sessionList
                .navigationTitle("Termini")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarVisibility(
                    horizontalSizeClass == .regular ? .visible : .hidden,
                    for: .navigationBar
                )
                .navigationSplitViewColumnWidth(GweiloTheme.sidebarWidth)
        } detail: {
            NavigationStack {
                if let selectedSession {
                    SessionDetailView(session: selectedSession, dataStore: dataStore)
                } else {
                    ContentUnavailableView(
                        "Izaberi termin",
                        systemImage: "figure.table.tennis",
                        description: Text("Izaberi termin iz liste za pregled rundi i rezultata.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ArenaBackground())
                }
            }
            // Keep the detail identity when folding; reset local scores and
            // filters only when opening a different session.
            .id(selectedSessionID)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: horizontalSizeClass, initial: true) {
            selectDefaultSessionIfNeeded()
        }
        .onChange(of: dataStore.sessions.map(\.id)) {
            if selectedSessionID != nil, selectedSession == nil {
                selectedSessionID = nil
                preferredCompactColumn = .sidebar
            }
            selectDefaultSessionIfNeeded()
        }
        .onChange(of: isShowingActiveSession, initial: true) {
            activeSessionDetailIsPresented = isShowingActiveSession
        }
        .alert("Termin nije dostupan", isPresented: $linkFailed) {
            Button("Pokušaj ponovo") { Task { await openRequestedSession() } }
            Button("Zatvori", role: .cancel) { if let requestedSessionID { didOpenRequestedSession(requestedSessionID) } }
        }
        .task(id: requestedSessionID) {
            await openRequestedSession()
        }
    }

    private var sessionList: some View {
        ZStack {
            GweiloTheme.background.ignoresSafeArea()

            if dataStore.isLoading, dataStore.sessions.isEmpty {
                GweiloFullScreenLoadingView("Učitavam termine…")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 26) {
                        if horizontalSizeClass != .regular {
                            SessionsHeader()
                        }
                        SessionsContent(
                            dataStore: dataStore,
                            selectedSessionID: selectedSessionID,
                            isSidebar: horizontalSizeClass == .regular,
                            openSession: openSession
                        )
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, horizontalSizeClass == .regular ? 16 : 0)
                    .padding(.bottom, 110)
                }
                .refreshable {
                    await dataStore.load()
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func openSession(_ session: SessionSummary) {
        selectedSessionID = session.id
        preferredCompactColumn = .detail
    }

    private func selectDefaultSessionIfNeeded() {
        guard horizontalSizeClass == .regular,
              selectedSessionID == nil,
              requestedSessionID == nil else { return }
        if let session = dataStore.activeSession
            ?? dataStore.sessions.max(by: { $0.createdAt < $1.createdAt }) {
            openSession(session)
        }
    }

    private func openRequestedSession() async {
        guard let requestedSessionID else { return }
        var requestedSession = dataStore.sessions.first {
            $0.id == requestedSessionID
        }
        if requestedSession == nil {
            requestedSession = try? await dataStore.linkedSession(requestedSessionID)
        }
        guard !Task.isCancelled, self.requestedSessionID == requestedSessionID else { return }
        guard let requestedSession else { linkFailed = true; return }
        linkedSummary = requestedSession
        openSession(requestedSession)
        didOpenRequestedSession(requestedSessionID)
    }
}

private struct SessionsHeader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isActiveAppTab) private var isActiveAppTab
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text("ISTORIJA MEČEVA")
                    .font(
                        GweiloTheme.labelFont(
                            size: 12,
                            relativeTo: .caption
                        )
                    )
                    .tracking(2)
                    .foregroundStyle(GweiloTheme.lime)

                Text("Termini")
                    .font(
                        GweiloTheme.displayFont(
                            size: 46,
                            relativeTo: .largeTitle
                        )
                    )
                    .textCase(.uppercase)
                    .tracking(0.2)
            }

            Spacer(minLength: 0)

            Color.clear
                .frame(width: 112, height: 104)
                .overlay(alignment: .topTrailing) {
                    LoopingBundleVideo(
                            resourceName: "SessionsHeader",
                            isPlaying: scenePhase == .active
                                && isActiveAppTab
                                && !reduceMotion
                    )
                    .frame(width: 148, height: 148)
                    .blendMode(.screen)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .offset(x: 10, y: -42)
                }
        }
        .frame(minHeight: 104, alignment: .top)
        .padding(.top, 18)
    }
}

private struct SessionsContent: View {
    let dataStore: AppDataStore
    let selectedSessionID: UUID?
    let isSidebar: Bool
    let openSession: (SessionSummary) -> Void

    private var activeSessions: [SessionSummary] {
        dataStore.sessions.filter { $0.status == .active }
    }

    private var historyGroups: [SessionMonthGroup] {
        let calendar = Calendar.autoupdatingCurrent
        let completedSessions = dataStore.sessions.filter {
            $0.status == .completed
        }
        let grouped = Dictionary(grouping: completedSessions) { session in
            calendar.date(
                from: calendar.dateComponents(
                    [.year, .month],
                    from: session.createdAt
                )
            ) ?? session.createdAt
        }

        return grouped
            .map { monthStart, sessions in
                SessionMonthGroup(
                    monthStart: monthStart,
                    sessions: sessions.sorted { $0.createdAt > $1.createdAt }
                )
            }
            .sorted { $0.monthStart > $1.monthStart }
    }

    var body: some View {
        if let errorMessage = dataStore.errorMessage,
           dataStore.sessions.isEmpty {
            ContentUnavailableView {
                Label("Termini nisu učitani", systemImage: "wifi.exclamationmark")
            } description: {
                Text(errorMessage)
            } actions: {
                Button("Pokušaj ponovo") {
                    Task { await dataStore.load() }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if dataStore.sessions.isEmpty {
            ContentUnavailableView(
                "Još nema termina",
                systemImage: "sportscourt",
                description: Text("Dodirni + da pokreneš prvi termin.")
            )
        } else {
            VStack(alignment: .leading, spacing: 30) {
                if let errorMessage = dataStore.errorMessage {
                    DataErrorNotice(
                        message: errorMessage,
                        retry: {
                            Task { await dataStore.load(forceRefresh: true) }
                        }
                    )
                }

                if !activeSessions.isEmpty {
                    VStack(spacing: 12) {
                        ForEach(activeSessions) { session in
                            ActiveSessionRecord(
                                session: session,
                                isSelected: isSidebar && selectedSessionID == session.id,
                                openSession: openSession
                            )
                        }
                    }
                }

                let groups = historyGroups
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 12) {
                        SessionSectionHeader(
                            title: group.title,
                            detail: dataStore.hasMoreSessions && group.id == groups.last?.id ? "" : "\(group.sessions.count) \(SessionHistoryFormatter.sessionWord(group.sessions.count))"
                        )

                        ForEach(group.sessions) { session in
                            CompletedSessionCard(
                                session: session,
                                rankings: dataStore.singlesRankings,
                                presentation: isSidebar ? .compact : .regular,
                                isSelected: isSidebar && selectedSessionID == session.id,
                                openSession: openSession
                            )
                        }
                    }
                }
                if dataStore.hasMoreSessions {
                    Button(dataStore.isLoadingOlderSessions ? "Učitavam…" : "Učitaj starije termine") {
                        Task { await dataStore.loadOlderSessions() }
                    }
                    .disabled(dataStore.isLoadingOlderSessions || dataStore.isSessionsLoading)
                    if let message = dataStore.sessionsErrorMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct SessionMonthGroup: Identifiable {
    let monthStart: Date
    let sessions: [SessionSummary]

    var id: Date { monthStart }
    var title: String {
        SessionHistoryFormatter.monthTitle(monthStart)
    }
}

private struct SessionSectionHeader: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(
                    GweiloTheme.labelFont(
                        size: 13,
                        relativeTo: .caption
                    )
                )
                .tracking(1.8)
                .foregroundStyle(GweiloTheme.accentBright)

            Spacer()

            Text(detail)
                .font(.caption.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
        }
    }
}

private struct SessionCardLink<Content: View>: View {
    let session: SessionSummary
    let isSelected: Bool
    let openSession: ((SessionSummary) -> Void)?
    @ViewBuilder let content: Content

    var body: some View {
        Group {
            if let openSession {
                Button {
                    openSession(session)
                } label: {
                    content
                }
            } else {
                NavigationLink(value: session) {
                    content
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white.opacity(isSelected ? 0.08 : 0))
                .allowsHitTesting(false)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ActiveSessionRecord: View {
    let session: SessionSummary
    let isSelected: Bool
    let openSession: (SessionSummary) -> Void

    private var currentRound: Int {
        max(session.currentRound ?? 1, 1)
    }

    private var progress: Double {
        guard session.totalRounds > 0 else { return 0 }
        return min(
            Double(currentRound) / Double(session.totalRounds),
            1
        )
    }

    var body: some View {
        SessionCardLink(
            session: session,
            isSelected: isSelected,
            openSession: openSession
        ) {
            GweiloCard(style: .live, minHeight: 148) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(SessionHistoryFormatter.fullDate(session.createdAt))
                        .font(
                            GweiloTheme.headingFont(
                                size: 20,
                                relativeTo: .title3
                            )
                        )
                        .foregroundStyle(GweiloTheme.bone)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Runda \(currentRound)")
                                .font(
                                    GweiloTheme.headingFont(
                                        size: 24,
                                        relativeTo: .title2
                                    )
                                )

                            Text("od \(session.totalRounds)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)

                            Spacer(minLength: 10)

                            Text(
                                SessionHistoryFormatter.matchSummary(session)
                            )
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }

                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.08))

                                Capsule()
                                    .fill(GweiloTheme.lime)
                                    .frame(
                                        width: proxy.size.width * progress
                                    )
                            }
                        }
                        .frame(height: 4)
                    }

                    HStack {
                        Label("Nastavi termin", systemImage: "play.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(GweiloTheme.lime)

                        Spacer()

                        Text("\(session.playerCount) igrača")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(ResponsiveButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Otvara aktivni termin")
    }
}

enum CompletedSessionCardPresentation: Equatable {
    case compact
    case regular
}

struct CompletedSessionCard: View {
    let session: SessionSummary
    let rankings: [RankingEntry]
    let presentation: CompletedSessionCardPresentation
    let isSelected: Bool
    let openSession: ((SessionSummary) -> Void)?

    init(
        session: SessionSummary,
        rankings: [RankingEntry],
        presentation: CompletedSessionCardPresentation = .regular,
        isSelected: Bool = false,
        openSession: ((SessionSummary) -> Void)? = nil
    ) {
        self.session = session
        self.rankings = rankings
        self.presentation = presentation
        self.isSelected = isSelected
        self.openSession = openSession
    }

    private var isCompact: Bool {
        presentation == .compact
    }

    private var bestRanking: RankingEntry? {
        ranking(named: session.bestPlayer)
    }

    private var worstRanking: RankingEntry? {
        ranking(named: session.worstPlayer)
    }

    var body: some View {
        SessionCardLink(
            session: session,
            isSelected: isSelected,
            openSession: openSession
        ) {
            GweiloCard(
                style: .neutral,
                minHeight: isCompact ? 120 : 128,
                contentPadding: isCompact ? 13 : 14
            ) {
                VStack(alignment: .leading, spacing: isCompact ? 6 : 7) {
                    Text(
                        SessionHistoryFormatter.cardDate(
                            session.createdAt
                        )
                    )
                    .font(
                        GweiloTheme.headingFont(
                            size: isCompact ? 18 : 20,
                            relativeTo: .title3
                        )
                    )
                    .foregroundStyle(GweiloTheme.bone)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                    Text(SessionHistoryFormatter.cardSummary(session))
                        .font(isCompact ? .caption2 : .caption)
                        .foregroundStyle(GweiloTheme.bone.opacity(0.58))
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)

                    if let bestPlayer = session.bestPlayer,
                       let bestDelta = session.bestDelta {
                        HStack(spacing: 0) {
                            CompletedSessionPerformer(
                                name: bestPlayer,
                                delta: bestDelta,
                                ranking: bestRanking,
                                color: GweiloTheme.lime,
                                presentation: presentation
                            )
                            .padding(.trailing, 16)

                            if session.worstPlayer != nil,
                               session.worstDelta != nil {
                                Rectangle()
                                    .fill(GweiloTheme.hairline)
                                    .frame(
                                        width: 1,
                                        height: isCompact ? 31 : 38
                                    )
                            }

                            if let worstPlayer = session.worstPlayer,
                               let worstDelta = session.worstDelta {
                                CompletedSessionPerformer(
                                    name: worstPlayer,
                                    delta: worstDelta,
                                    ranking: worstRanking,
                                    color: GweiloTheme.coral,
                                    presentation: presentation
                                )
                                .padding(.leading, 16)
                            }
                        }
                        .padding(.top, isCompact ? 8 : 6)
                    } else if let worstPlayer = session.worstPlayer,
                              let worstDelta = session.worstDelta {
                        CompletedSessionPerformer(
                            name: worstPlayer,
                            delta: worstDelta,
                            ranking: worstRanking,
                            color: GweiloTheme.coral,
                            presentation: presentation
                        )
                        .padding(.top, isCompact ? 8 : 6)
                    }
                }
                .frame(
                    maxWidth: .infinity,
                    maxHeight: .infinity,
                    alignment: .topLeading
                )
            }
            .contentShape(.rect)
        }
        .buttonStyle(ResponsiveButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Otvara završeni termin")
    }

    private func ranking(named name: String?) -> RankingEntry? {
        guard let name else { return nil }
        return rankings.first {
            $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
    }
}

private struct CompletedSessionPerformer: View {
    let name: String
    let delta: Int
    let ranking: RankingEntry?
    let color: Color
    let presentation: CompletedSessionCardPresentation

    private var isCompact: Bool {
        presentation == .compact
    }

    var body: some View {
        HStack(spacing: isCompact ? 6 : 8) {
            PlayerIdentityAvatar(
                name: name,
                initials: ranking?.initials ?? initials,
                avatarURL: ranking?.avatarURL,
                size: isCompact ? 29 : 35
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(
                        isCompact
                            ? .caption2.weight(.semibold)
                            : .caption.weight(.semibold)
                    )
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                Text(delta > 0 ? "+\(delta) Elo" : "\(delta) Elo")
                    .font(
                        isCompact
                            ? .caption2.weight(.bold)
                            : .caption.weight(.bold)
                    )
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
        }
    }

    private var initials: String {
        name
            .split(separator: " ")
            .prefix(2)
            .compactMap(\.first)
            .map(String.init)
            .joined()
            .uppercased()
    }
}

private enum SessionHistoryFormatter {
    static let locale = Locale(identifier: "sr_Latn_RS")

    static func monthTitle(_ date: Date) -> String {
        date.formatted(
            .dateTime
                .month(.wide)
                .year()
                .locale(locale)
        )
        .uppercased()
    }

    static func cardDate(_ date: Date) -> String {
        date.formatted(
            .dateTime
                .weekday(.wide)
                .day()
                .month(.wide)
                .locale(locale)
        )
        .replacingOccurrences(of: ".", with: "")
        .capitalized(with: locale)
    }

    static func fullDate(_ date: Date) -> String {
        date.formatted(
            .dateTime
                .weekday(.wide)
                .day()
                .month(.wide)
                .locale(locale)
        )
    }

    static func matchSummary(_ session: SessionSummary) -> String {
        var values: [String] = []
        if session.singlesMatches > 0 {
            values.append(
                "\(session.singlesMatches) \(singlesWord(session.singlesMatches))"
            )
        }
        if session.doublesMatches > 0 {
            values.append(
                "\(session.doublesMatches) \(doublesWord(session.doublesMatches))"
            )
        }
        return values.joined(separator: " · ")
    }

    static func cardSummary(_ session: SessionSummary) -> String {
        let matches = matchSummary(session)
        guard !matches.isEmpty else {
            return "\(session.playerCount) igrača"
        }
        return "\(session.playerCount) igrača · \(matches)"
    }

    static func sessionWord(_ value: Int) -> String {
        pluralized(value, one: "termin", few: "termina", many: "termina")
    }

    private static func singlesWord(_ value: Int) -> String {
        pluralized(value, one: "singl", few: "singla", many: "singlova")
    }

    private static func doublesWord(_ value: Int) -> String {
        pluralized(value, one: "dubl", few: "dubla", many: "dublova")
    }

    private static func pluralized(
        _ value: Int,
        one: String,
        few: String,
        many: String
    ) -> String {
        let lastTwo = abs(value) % 100
        let last = abs(value) % 10
        if last == 1, lastTwo != 11 {
            return one
        }
        if (2...4).contains(last), !(12...14).contains(lastTwo) {
            return few
        }
        return many
    }
}

struct StartSessionView: View {
    private enum Step {
        case setup
        case review

        var title: String {
            switch self {
            case .setup: "Novi termin"
            case .review: "Raspored"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var columnsMinimumWidth = 620.0
    let dataStore: AppDataStore
    let onCreated: (SessionSummary) -> Void
    private let previewMode: Bool

    @State private var step = Step.setup
    @State private var draft = SessionCreationDraft(automaticallyCountsPlayers: true)
    @State private var availablePlayers: [SessionCreationPlayer] = []
    @State private var playerRatings: [EloCalculatorPlayer] = []
    @State private var preview: SessionSchedulePreview?
    @State private var isLoadingPlayers = true
    @State private var isPreparingSchedule = false
    @State private var isCreating = false
    @State private var isEditingFirstRound = false
    @State private var errorMessage: String?

    init(
        dataStore: AppDataStore,
        previewMode: Bool = false,
        onCreated: @escaping (SessionSummary) -> Void = { _ in }
    ) {
        self.dataStore = dataStore
        self.previewMode = previewMode
        self.onCreated = onCreated

        #if DEBUG
        if previewMode {
            _step = State(initialValue: .setup)
            _availablePlayers = State(
                initialValue: SessionCreationPlayer.previewPlayers
            )
            _isLoadingPlayers = State(initialValue: false)
            if ProcessInfo.processInfo.arguments.contains("-first-round-preview") {
                let players = Array(SessionCreationPlayer.previewPlayers.prefix(4))
                _step = State(initialValue: .review)
                _draft = State(initialValue: SessionCreationDraft(playerCount: 4, selectedPlayers: players))
                let pairings = [
                    [[0, 1], [2, 3]], [[0, 2], [1, 3]], [[0, 3], [1, 2]],
                    [[0, 1, 2, 3]], [[0, 2, 1, 3]], [[0, 3, 1, 2]]
                ]
                let rounds = pairings.enumerated().map { index, matches in
                    SessionScheduleRound(
                        id: String(index + 1), roundNumber: index + 1,
                        matches: matches.map { indices in
                            SessionScheduleMatch(type: index < 3 ? .singles : .doubles, players: indices.map { players[$0] })
                        }, isDynamic: nil
                    )
                }
                _preview = State(initialValue: SessionSchedulePreview(playerCount: 4, players: players, rounds: rounds, fourPlayerFormat: .mixed))
            }
            return
        }
        #endif
        if dataStore.hasLoadedAvailableSessionPlayers {
            _availablePlayers = State(
                initialValue: dataStore.cachedAvailableSessionPlayers
            )
            _isLoadingPlayers = State(initialValue: false)
        }
        _playerRatings = State(initialValue: dataStore.cachedCalculatorPlayers)
    }

    var body: some View {
        GeometryReader { geometry in
            let usesColumns = geometry.size.width >= columnsMinimumWidth
            ZStack {
                ArenaBackground()

                Group {
                    switch step {
                    case .setup:
                        SessionSetupStep(
                            draft: $draft,
                            players: availablePlayers,
                            playerRatings: playerRatings,
                            isLoading: isLoadingPlayers,
                            usesColumns: usesColumns
                        )
                        .disabled(isPreparingSchedule)
                    case .review:
                        SessionReviewStep(
                            draft: draft,
                            preview: preview,
                            isRandomizing: isPreparingSchedule,
                            usesColumns: usesColumns,
                            isEditingFirstRound: $isEditingFirstRound,
                            swapPlayers: swapFirstRoundPlayers,
                            randomize: {
                                Task { await prepareSchedule(showReview: false) }
                            }
                        )
                        .disabled(isCreating || isPreparingSchedule)
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SessionCreationFooter(
                    title: footerTitle,
                    isWorking: isPreparingSchedule || isCreating,
                    isEnabled: canContinue,
                    usesColumns: usesColumns,
                    action: continueFlow
                )
            }
        }
        .navigationTitle(step.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(.visible, for: .navigationBar)
        .toolbarVisibility(.hidden, for: .tabBar)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Nazad", systemImage: "chevron.left", action: goBack)
                    .disabled(isCreating || isEditingFirstRound)
            }
        }
        .task {
            if !previewMode {
                await loadPlayers()
            }
        }
        .alert("Nije moguće nastaviti", isPresented: showsErrorBinding) {
            Button("U redu", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "Pokušaj ponovo.")
        }
        .preferredColorScheme(.dark)
    }

    private var showsErrorBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private var footerTitle: String {
        switch step {
        case .setup:
            draft.selectedPlayers.count < 2
                ? "Izaberi najmanje 2 igrača"
                : "Napravi raspored"
        case .review: "Pokreni termin"
        }
    }

    private var canContinue: Bool {
        switch step {
        case .setup:
            draft.canPreview && !isLoadingPlayers
        case .review:
            preview != nil && !isEditingFirstRound
        }
    }

    private func goBack() {
        guard step == .review else {
            dismiss()
            return
        }
        withAnimation(.smooth) {
            step = .setup
        }
    }

    private func continueFlow() {
        guard canContinue, !isPreparingSchedule, !isCreating else { return }
        switch step {
        case .setup:
            Task { await prepareSchedule() }
        case .review:
            Task { await createSession() }
        }
    }

    private func loadPlayers() async {
        isLoadingPlayers = availablePlayers.isEmpty
        defer { isLoadingPlayers = false }
        do {
            async let playersRequest = dataStore.availableSessionPlayers(forceRefresh: true)
            async let ratingsRequest = dataStore.calculatorPlayers(forceRefresh: true)
            let (players, ratings) = try await (playersRequest, ratingsRequest)
            availablePlayers = players
            playerRatings = ratings
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func prepareSchedule(showReview: Bool = true) async {
        isPreparingSchedule = true
        defer { isPreparingSchedule = false }
        do {
            preview = try await dataStore.prepareSessionPreview(
                from: draft,
                currentPreview: preview,
                randomizing: !showReview
            )
            if showReview {
                withAnimation(.smooth) { step = .review }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createSession() async {
        guard let preview else { return }
        isCreating = true
        defer { isCreating = false }
        do {
            let session = try await dataStore.createSession(
                from: draft,
                preview: preview
            )
            onCreated(session)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func swapFirstRoundPlayers(_ sourceID: UUID, _ targetID: UUID) {
        guard let preview, !isCreating, !isPreparingSchedule else { return }
        do {
            self.preview = try SessionFirstRoundEditor.swapping(sourceID, with: targetID, in: preview)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

#if DEBUG
struct StartSessionPreviewScreen: View {
    private let dataStore = AppDataStore(
        configuration: AppConfiguration(
            supabaseURL: URL(string: "https://example.supabase.co")!,
            supabaseAnonKey: "preview",
            apiBaseURL: URL(string: "https://www.gweilo.lol")!
        ),
        session: AuthSession(
            accessToken: "preview",
            refreshToken: "preview",
            expiresIn: 3_600,
            expiresAt: nil,
            user: AuthenticatedUser(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                email: "preview@example.com"
            )
        )
    )

    var body: some View {
        NavigationStack {
            StartSessionView(dataStore: dataStore, previewMode: true)
        }
    }
}

private extension SessionCreationPlayer {
    static let previewPlayers = zip(
        (1...8).map {
            UUID(
                uuidString: String(
                    format: "00000000-0000-0000-0000-%012d",
                    $0
                )
            )!
        },
        [
            "Ivan", "Gara", "Leo", "Miladin",
            "Andrej", "Marie", "Bata Sena", "Nemanja"
        ]
    ).enumerated().map { index, pair in
        SessionCreationPlayer(
            id: pair.0,
            name: pair.1,
            avatarURL: nil,
            elo: 1_720 - index * 73
        )
    }
}
#endif

private struct SessionSetupStep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var draft: SessionCreationDraft
    let players: [SessionCreationPlayer]
    let playerRatings: [EloCalculatorPlayer]
    let isLoading: Bool
    let usesColumns: Bool
    @Namespace private var playerTransition
    @State private var placeholderSheet: PlaceholderSheetToken?

    private var availablePlayers: [SessionCreationPlayer] {
        let selectedIDs = Set(draft.selectedPlayers.map(\.id))
        return players.filter { !selectedIDs.contains($0.id) }
    }

    var body: some View {
        Group {
            if usesColumns {
                HStack(spacing: 0) {
                    ScrollView {
                        setupControls.padding(20)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    Divider()
                    ScrollView {
                        selectedLineup.padding(20)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        setupControls
                        selectedLineup
                    }
                    .padding(20)
                }
            }
        }
        .scrollIndicators(.hidden)
        .animation(reduceMotion ? nil : .smooth, value: draft.selectedPlayers.count)
        .sheet(item: $placeholderSheet) { _ in
            PlaceholderPlayerSheet(addPlayer: addPlaceholder)
        }
    }

    private var setupControls: some View {
        VStack(alignment: .leading, spacing: 20) {
            if isLoading {
                GweiloLoadingView("Učitavam igrače…")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
            } else {
                AvailableSessionPlayerRail(
                    players: availablePlayers,
                    isSelectionFull: draft.isSelectionFull,
                    namespace: playerTransition,
                    selectPlayer: selectPlayer,
                    addGuest: presentPlaceholderSheet,
                    usesGrid: usesColumns
                )

                if draft.playerCount == 4 || draft.playerCount == 6 {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("FORMAT")
                            .font(.caption.weight(.black))
                            .tracking(1.4)
                            .foregroundStyle(GweiloTheme.accentBright)

                        Picker("Format", selection: selectedFormat) {
                            ForEach(FourPlayerSessionFormat.allCases) { format in
                                Text(format.label).tag(format)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    @ViewBuilder
    private var selectedLineup: some View {
        if !isLoading {
            if draft.usesDoublesTeams {
                SessionDoublesTeamBuilder(
                    draft: $draft,
                    namespace: playerTransition,
                    reduceMotion: reduceMotion
                )
            } else if draft.selectedPlayers.isEmpty {
                SessionPlayerCountPlaceholder()
                    .transition(.opacity)
            } else {
                SessionSelectedPlayerBuilder(
                    draft: $draft,
                    ratingsByPlayerID: ratingsByPlayerID,
                    namespace: playerTransition,
                    reduceMotion: reduceMotion
                )
            }
        }
    }

    private func selectPlayer(_ player: SessionCreationPlayer) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            draft.toggle(player)
        }
    }

    private func presentPlaceholderSheet() {
        placeholderSheet = PlaceholderSheetToken()
    }

    private func addPlaceholder(_ name: String) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            draft.addPlaceholder(named: name)
        }
    }

    private var ratingsByPlayerID: [UUID: SessionPlayerRatingSnapshot] {
        SessionPlayerRatingSnapshot.makeLookup(players: players, ratings: playerRatings)
    }

    private var selectedFormat: Binding<FourPlayerSessionFormat> {
        Binding(
            get: {
                draft.playerCount == 6
                    ? draft.sixPlayerFormat
                    : draft.fourPlayerFormat
            },
            set: { format in
                if draft.playerCount == 6 {
                    draft.sixPlayerFormat = format
                } else {
                    draft.fourPlayerFormat = format
                }
            }
        )
    }
}

private struct PlaceholderSheetToken: Identifiable {
    let id = UUID()
}

private struct PlaceholderPlayerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var isNameFocused: Bool
    let addPlayer: (String) -> Void

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canAdd: Bool {
        !trimmedName.isEmpty && trimmedName.count <= 80
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ime gosta", text: $name)
                        .focused($isNameFocused)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit(addAndDismiss)
                } footer: {
                    Text(
                        "Mečevi će biti vidljivi u terminu, ali neće uticati na ELO ili statistiku. Najviše 80 znakova."
                    )
                }
            }
            .navigationTitle("Gost")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Otkaži", action: dismiss.callAsFunction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Dodaj", action: addAndDismiss)
                        .disabled(!canAdd)
                }
            }
            .task { isNameFocused = true }
        }
        .presentationDetents([.medium])
    }

    private func addAndDismiss() {
        guard canAdd else { return }
        addPlayer(trimmedName)
        dismiss()
    }
}

private struct SessionPlayerCountPlaceholder: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isActiveAppTab) private var isActiveAppTab
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        LoopingBundleVideo(
            resourceName: "SessionPlayerCountPlaceholder",
            isPlaying: scenePhase == .active
                && isActiveAppTab
                && !reduceMotion
        )
        .frame(maxWidth: 280)
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PlayerRailScrollEdges: Equatable {
    let showsLeadingFade: Bool
    let showsTrailingFade: Bool

    static let hidden = PlayerRailScrollEdges(
        showsLeadingFade: false,
        showsTrailingFade: false
    )
}

private struct AvailableSessionPlayerRail: View {
    let players: [SessionCreationPlayer]
    let isSelectionFull: Bool
    let namespace: Namespace.ID
    let selectPlayer: (SessionCreationPlayer) -> Void
    let addGuest: () -> Void
    var usesGrid = false
    @State private var scrollEdges = PlayerRailScrollEdges.hidden

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DOSTUPNI IGRAČI")
                .font(.caption.weight(.black))
                .tracking(1.4)
                .foregroundStyle(GweiloTheme.accentBright)

            ZStack(alignment: .leading) {
                if usesGrid {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 12)], spacing: 16) {
                        ForEach(players) { player in
                            AvailableSessionPlayerButton(
                                player: player,
                                isDisabled: isSelectionFull,
                                namespace: namespace,
                                action: { selectPlayer(player) }
                            )
                        }

                        SessionGuestPlayerButton(
                            isDisabled: isSelectionFull,
                            action: addGuest
                        )
                    }
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(players) { player in
                                AvailableSessionPlayerButton(
                                    player: player,
                                    isDisabled: isSelectionFull,
                                    namespace: namespace,
                                    action: { selectPlayer(player) }
                                )
                                .transition(
                                    .opacity.combined(
                                        with: .scale(scale: 0.96)
                                    )
                                )
                            }

                            SessionGuestPlayerButton(
                                isDisabled: isSelectionFull,
                                action: addGuest
                            )
                        }
                        .padding(.horizontal, 2)
                    }
                    .scrollIndicators(.hidden)
                    .onScrollGeometryChange(
                        for: PlayerRailScrollEdges.self
                    ) { geometry in
                        let offset = max(0, geometry.contentOffset.x)
                        let maximumOffset = max(
                            0,
                            geometry.contentSize.width
                                - geometry.containerSize.width
                        )
                        return PlayerRailScrollEdges(
                            showsLeadingFade: offset > 4,
                            showsTrailingFade: offset < maximumOffset - 4
                        )
                    } action: { _, newValue in
                        if scrollEdges != newValue {
                            scrollEdges = newValue
                        }
                    }
                    .overlay {
                        PlayerRailEdgeFades(edges: scrollEdges)
                    }
                    .transition(.opacity)
                }
            }
            .frame(height: usesGrid ? nil : 84)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Dostupni igrači")
    }
}

private struct PlayerRailEdgeFades: View {
    let edges: PlayerRailScrollEdges

    var body: some View {
        HStack(spacing: 0) {
            edgeFade(startPoint: .leading, endPoint: .trailing)
                .opacity(edges.showsLeadingFade ? 1 : 0)

            Spacer(minLength: 0)

            edgeFade(startPoint: .trailing, endPoint: .leading)
                .opacity(edges.showsTrailingFade ? 1 : 0)
        }
        .animation(.easeOut(duration: 0.15), value: edges)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func edgeFade(
        startPoint: UnitPoint,
        endPoint: UnitPoint
    ) -> some View {
        LinearGradient(
            colors: [
                GweiloTheme.background,
                GweiloTheme.background.opacity(0)
            ],
            startPoint: startPoint,
            endPoint: endPoint
        )
        .frame(width: 30)
    }
}

private struct AvailableSessionPlayerButton: View {
    let player: SessionCreationPlayer
    let isDisabled: Bool
    let namespace: Namespace.ID
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                PlayerIdentityAvatar(
                    name: player.name,
                    initials: player.initials,
                    avatarURL: player.avatarURL,
                    size: 56
                )
                .matchedGeometryEffect(id: player.id, in: namespace)

                Text(player.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(width: 68)
        }
        .buttonStyle(ResponsiveButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)
        .accessibilityLabel("Dodaj \(player.name)")
    }
}

private struct SessionGuestPlayerButton: View {
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Circle()
                    .strokeBorder(
                        GweiloTheme.accentBright.opacity(0.75),
                        style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    )
                    .frame(width: 56, height: 56)
                    .overlay {
                        Image(systemName: "person.badge.plus")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(GweiloTheme.accentBright)
                    }

                Text("Gost")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GweiloTheme.accentBright)
            }
            .frame(width: 68)
        }
        .buttonStyle(ResponsiveButtonStyle())
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.4 : 1)
        .accessibilityLabel("Dodaj gosta")
        .accessibilityHint(
            "Dodaje gosta bez naloga. Njegovi mečevi ne utiču na ELO."
        )
    }
}

private enum SessionDoublesTeam: Int, CaseIterable, Identifiable {
    case a
    case b
    case c

    var id: Self { self }

    var letter: String {
        switch self {
        case .a: "A"
        case .b: "B"
        case .c: "C"
        }
    }

    var startIndex: Int {
        rawValue * 2
    }
}

private struct SessionDoublesTeamBuilder: View {
    @Binding var draft: SessionCreationDraft
    let namespace: Namespace.ID
    let reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("DUBL TIMOVI")
                    .font(.caption.weight(.black))
                    .tracking(1.4)
                    .foregroundStyle(GweiloTheme.accentBright)

                Spacer()

                Text("\(draft.selectedPlayers.count)/6")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, 4)

            ForEach(SessionDoublesTeam.allCases) { team in
                SessionDoublesTeamRow(
                    team: team,
                    players: draft.players(inDoublesTeam: team.rawValue),
                    namespace: namespace,
                    removePlayer: { playerIndex in
                        removePlayer(at: team.startIndex + playerIndex)
                    }
                )
            }
        }
    }

    private func removePlayer(at index: Int) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            draft.removeSelectedPlayer(at: index)
        }
    }
}

private struct SessionSelectedPlayerBuilder: View {
    @Binding var draft: SessionCreationDraft
    let ratingsByPlayerID: [UUID: SessionPlayerRatingSnapshot]
    let namespace: Namespace.ID
    let reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("IZABRANI IGRAČI")
                    .font(.caption.weight(.black))
                    .tracking(1.4)
                    .foregroundStyle(GweiloTheme.accentBright)

                Spacer()

                Text(
                    "\(draft.selectedPlayers.count)/6"
                )
                .font(.caption.monospacedDigit().weight(.bold))
                .foregroundStyle(.secondary)
            }
            .padding(.bottom, 4)

            if draft.selectedPlayers.isEmpty {
                Text("Dodaj igrače sa liste ili pozovi gosta.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
            }

            ForEach(Array(draft.selectedPlayers.enumerated()), id: \.element.id) { index, player in
                SessionSelectedPlayerRow(
                    player: player,
                    projection: projection(for: player),
                    namespace: namespace,
                    remove: { removePlayer(at: index) }
                )
            }
        }
    }

    private func removePlayer(at index: Int) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            draft.removeSelectedPlayer(at: index)
        }
    }

    private func projection(
        for player: SessionCreationPlayer
    ) -> SessionPlayerEloProjection? {
        SessionPlayerEloProjection.make(
            for: player,
            selectedPlayers: draft.selectedPlayers,
            ratingsByPlayerID: ratingsByPlayerID
        )
    }
}

private struct SessionSelectedPlayerRow: View {
    let player: SessionCreationPlayer
    let projection: SessionPlayerEloProjection?
    let namespace: Namespace.ID
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            HStack(spacing: 12) {
                PlayerIdentityAvatar(
                    name: player.name,
                    initials: player.initials,
                    avatarURL: player.avatarURL,
                    size: 46
                )
                .matchedGeometryEffect(id: player.id, in: namespace)

                VStack(alignment: .leading, spacing: 3) {
                    Text(player.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let projection {
                        HStack(spacing: 4) {
                            SessionNumberFlow(value: projection.currentElo)
                            Text("singl Elo")
                        }
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                    } else {
                        Text("Bez Elo rejtinga")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                if let projection, projection.hasOpponents {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text("UKUPNO ELO POENA")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.7)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 5) {
                            SessionNumberFlow(
                                value: projection.minimumChange,
                                showsSign: true
                            )
                            .foregroundStyle(GweiloTheme.coral)

                            Text("…")
                                .foregroundStyle(GweiloTheme.muted)

                            SessionNumberFlow(
                                value: projection.maximumChange,
                                showsSign: true
                            )
                            .foregroundStyle(GweiloTheme.lime)
                        }
                        .font(.subheadline.monospacedDigit().weight(.bold))
                    }
                } else if projection != nil {
                    Text("Dodaj protivnika")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(ResponsiveButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .frame(height: 68)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .transition(.opacity)
    }

    private var accessibilityLabel: String {
        guard let projection else {
            return "Ukloni \(player.name), bez Elo rejtinga"
        }
        guard projection.hasOpponents else {
            return "Ukloni \(player.name), \(projection.currentElo) singl Elo"
        }
        return "Ukloni \(player.name), \(projection.currentElo) singl Elo, \(projection.minimumChange) poena ako izgubi od svih, plus \(projection.maximumChange) ako pobedi sve"
    }
}

private struct SessionNumberFlow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Int
    var showsSign = false

    var body: some View {
        Text(formattedValue)
            .contentTransition(.numericText(value: Double(value)))
            .animation(
                reduceMotion ? nil : .snappy(duration: 0.32),
                value: value
            )
            .accessibilityLabel(accessibilityValue)
    }

    private var formattedValue: String {
        if showsSign, value > 0 {
            return "+\(value)"
        }
        if value < 0 {
            return "−\(abs(value))"
        }
        return "\(value)"
    }

    private var accessibilityValue: String {
        value > 0 ? "plus \(value)" : "\(value)"
    }
}

private struct SessionDoublesTeamRow: View {
    let team: SessionDoublesTeam
    let players: [SessionCreationPlayer]
    let namespace: Namespace.ID
    let removePlayer: (Int) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(team.letter)
                .font(
                    GweiloTheme.displayFont(
                        size: 24,
                        relativeTo: .title3
                    )
                )
                .foregroundStyle(
                    players.count == 2
                        ? GweiloTheme.lime
                        : GweiloTheme.muted
                )
                .frame(width: 24)

            ForEach(0..<2, id: \.self) { playerIndex in
                SessionPlayerSlot(
                    player: players.indices.contains(playerIndex)
                        ? players[playerIndex]
                        : nil,
                    emptyLabel: "Igrač",
                    namespace: namespace,
                    remove: { removePlayer(playerIndex) }
                )

                if playerIndex == 0 {
                    Divider()
                        .frame(height: 38)
                }
            }
        }
        .frame(height: 66)
        .overlay(alignment: .bottom) {
            Divider()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tim \(team.letter)")
    }
}

private struct SessionPlayerSlot: View {
    let player: SessionCreationPlayer?
    let emptyLabel: String
    let namespace: Namespace.ID
    let remove: () -> Void

    var body: some View {
        Group {
            if let player {
                Button(action: remove) {
                    HStack(spacing: 8) {
                        PlayerIdentityAvatar(
                            name: player.name,
                            initials: player.initials,
                            avatarURL: player.avatarURL,
                            size: 42
                        )
                        .matchedGeometryEffect(id: player.id, in: namespace)

                        Text(player.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(ResponsiveButtonStyle())
                .accessibilityLabel("Ukloni \(player.name)")
                .transition(.opacity)
            } else {
                HStack(spacing: 8) {
                    Circle()
                        .strokeBorder(
                            GweiloTheme.hairline,
                            style: StrokeStyle(
                                lineWidth: 1,
                                dash: [3, 3]
                            )
                        )
                        .frame(width: 42, height: 42)
                        .overlay {
                            Image(systemName: "plus")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(GweiloTheme.muted)
                        }

                    Text(emptyLabel)
                        .font(.subheadline)
                        .foregroundStyle(GweiloTheme.muted)

                    Spacer(minLength: 0)
                }
                .accessibilityHidden(true)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SessionReviewStep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let draft: SessionCreationDraft
    let preview: SessionSchedulePreview?
    let isRandomizing: Bool
    let usesColumns: Bool
    @Binding var isEditingFirstRound: Bool
    let swapPlayers: (UUID, UUID) -> Void
    let randomize: () -> Void
    @State private var shuffleTrigger = 0

    var body: some View {
        Group {
            if usesColumns {
                HStack(spacing: 0) {
                    ScrollView {
                        summary.padding(20)
                    }
                    .frame(width: GweiloTheme.sidebarWidth)
                    Divider()
                    schedule
                        .frame(minWidth: 0, maxWidth: .infinity)
                }
            } else {
                schedule
            }
        }
        .scrollIndicators(.hidden)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: shuffleSchedule) {
                    Image(systemName: "shuffle")
                        .rotationEffect(
                            .degrees(
                                reduceMotion
                                    ? 0
                                    : Double(shuffleTrigger) * 180
                            )
                        )
                        .animation(
                            reduceMotion
                                ? nil
                                : .smooth(duration: 0.24),
                            value: shuffleTrigger
                        )
                }
                .disabled(isRandomizing || isEditingFirstRound)
                .accessibilityLabel(randomizeTitle)
                .accessibilityHint(
                    draft.usesDoublesTeams
                        ? "Menja singl parove, ali čuva izabrane dubl timove"
                        : "Pravi drugačiji raspored mečeva"
                )
            }
        }
        .sensoryFeedback(.selection, trigger: shuffleTrigger)
    }

    private var schedule: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if let preview {
                    if draft.usesDoublesTeams && !usesColumns {
                        SessionReviewTeams(teams: draft.doublesTeams)
                    }

                    ForEach(preview.rounds) { round in
                        VStack(spacing: 0) {
                            if let phase = phaseHeader(before: round) {
                                SchedulePhaseHeader(title: phase.title, detail: phase.detail)
                            }
                            if round.roundNumber == 1 {
                                FirstRoundScheduleEditor(
                                    round: round,
                                    players: preview.players,
                                    forbiddenMatchups: Set(draft.doublesTeams.map { Set($0.map(\.id)) }),
                                    isDragging: $isEditingFirstRound,
                                    swapPlayers: swapPlayers
                                )
                            } else {
                                ScheduleRoundCard(round: round, reduceMotion: reduceMotion)
                            }
                        }
                        .animation(.easeOut(duration: 0.16)) { content in
                            content.opacity(isEditingFirstRound && round.roundNumber != 1 ? 0.3 : 1)
                        }
                        .allowsHitTesting(round.roundNumber == 1 || !isEditingFirstRound)
                        .accessibilityHidden(isEditingFirstRound && round.roundNumber != 1)
                    }
                } else {
                    GweiloLoadingView("Pravim raspored…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 60)
                }
            }
            .padding(20)
        }
        .scrollDisabled(isEditingFirstRound)
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 20) {
            SectionHeading(title: "Pregled termina")
            LabeledContent("Igrači", value: "\(draft.selectedPlayers.count)")
            if let preview {
                LabeledContent("Runde", value: "\(preview.rounds.count)")
            }
            Divider()
            if draft.usesDoublesTeams {
                ForEach(Array(draft.doublesTeams.enumerated()), id: \.offset) { index, team in
                    SessionReviewTeamCard(
                        index: index,
                        players: team,
                        color: [GweiloTheme.lime, GweiloTheme.cyan, GweiloTheme.accentBright][index]
                    )
                    .frame(maxWidth: .infinity)
                }
            } else {
                ForEach(draft.selectedPlayers) { player in
                    HStack(spacing: 12) {
                        PlayerIdentityAvatar(
                            name: player.name,
                            initials: player.initials,
                            avatarURL: player.avatarURL,
                            size: 36
                        )
                        Text(player.name)
                            .font(.body)
                    }
                }
            }
        }
    }

    private var randomizeTitle: String {
        draft.keepsMixedScheduleOrder
            ? "Promeni singl raspored"
            : "Promeni raspored"
    }

    private func phaseHeader(
        before round: SessionScheduleRound
    ) -> (title: String, detail: String?)? {
        switch (
            draft.playerCount,
            draft.selectedFormat,
            round.roundNumber
        ) {
        case (6, .mixed, 5):
            ("ZAVRŠNICA", nil)
        case (6, .singles, 1), (4, .singles, 1):
            ("PRVI DEO", nil)
        case (6, .singles, 6), (4, .singles, 4):
            ("DRUGI DEO", nil)
        case (4, .mixed, 1):
            ("SINGLOVI", "svako igra protiv svakoga")
        case (4, .mixed, 4):
            ("DUBLOVI", "svako igra sa svakim partnerom")
        default:
            nil
        }
    }

    private func shuffleSchedule() {
        shuffleTrigger += 1
        randomize()
    }
}

private struct SessionReviewTeams: View {
    let teams: [[SessionCreationPlayer]]

    private let colors = [
        GweiloTheme.lime,
        GweiloTheme.cyan,
        GweiloTheme.accentBright
    ]

    var body: some View {
        VStack(spacing: 12) {
            Text("DUBL PAROVI")
                .font(.caption2.weight(.black))
                .tracking(1.2)
                .foregroundStyle(.secondary)

            HStack(spacing: 0) {
                ForEach(Array(teams.enumerated()), id: \.offset) {
                    index,
                    team in
                    SessionReviewTeamCard(
                        index: index,
                        players: team,
                        color: colors[index]
                    )
                    .frame(maxWidth: .infinity)

                    if index < teams.count - 1 {
                        Divider()
                            .frame(height: 48)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct SessionReviewTeamCard: View {
    let index: Int
    let players: [SessionCreationPlayer]
    let color: Color

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: -8) {
                ForEach(players) { player in
                    PlayerIdentityAvatar(
                        name: player.name,
                        initials: player.initials,
                        avatarURL: player.avatarURL,
                        size: 30
                    )
                    .overlay {
                        Circle()
                            .stroke(GweiloTheme.background, lineWidth: 2)
                    }
                }
            }

            HStack(spacing: 4) {
                Text(teamLetter)
                    .font(.caption2.weight(.black))
                    .foregroundStyle(color)

                Text(players.map(\.name).joined(separator: " i "))
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Tim \(teamLetter), "
                + players.map(\.name).joined(separator: " i ")
        )
    }

    private var teamLetter: String {
        ["A", "B", "C"][index]
    }
}

private struct SchedulePhaseHeader: View {
    let title: String
    let detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.caption2.weight(.black))
                .tracking(1.2)
                .foregroundStyle(GweiloTheme.lime)

            if let detail {
                Text("·")
                    .foregroundStyle(.tertiary)

                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 18)
        .padding(.bottom, 6)
    }
}

private struct FirstRoundPlayerFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] { [:] }

    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Keep the avatar and name alive when a player crosses from one side to the
/// other, so their internal placement animates along with the whole player.
private struct FirstRoundPlayerLabelLayout: Layout {
    let trailing: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let avatar = subviews[0].sizeThatFits(.unspecified)
        let name = subviews[1].sizeThatFits(ProposedViewSize(
            width: proposal.width.map { max(0, $0 - avatar.width - 7) }, height: nil
        ))
        return CGSize(width: proposal.width ?? avatar.width + 7 + name.width, height: max(avatar.height, name.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let avatar = subviews[0].sizeThatFits(.unspecified)
        let nameProposal = ProposedViewSize(width: max(0, bounds.width - avatar.width - 7), height: nil)
        let name = subviews[1].sizeThatFits(nameProposal)
        let avatarX = trailing ? bounds.maxX - avatar.width / 2 : bounds.minX + avatar.width / 2
        let nameX = trailing ? bounds.maxX - avatar.width - 7 - name.width / 2 : bounds.minX + avatar.width + 7 + name.width / 2
        subviews[0].place(at: CGPoint(x: avatarX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(avatar))
        subviews[1].place(at: CGPoint(x: nameX, y: bounds.midY), anchor: .center, proposal: nameProposal)
    }
}

private struct FirstRoundScheduleEditor: View {
    private struct DragState {
        let playerID: UUID
        let origin: CGPoint
        let location: CGPoint
        let translation: CGSize

        var center: CGPoint {
            CGPoint(x: origin.x + translation.width, y: origin.y + translation.height)
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let round: SessionScheduleRound
    let players: [SessionCreationPlayer]
    let forbiddenMatchups: Set<Set<UUID>>
    @Binding var isDragging: Bool
    let swapPlayers: (UUID, UUID) -> Void
    @State private var frames: [Int: CGRect] = [:]
    @State private var drag: DragState?
    @GestureState private var gestureActive = false

    private var restingPlayers: [SessionCreationPlayer] {
        let playing = Set(round.matches.flatMap(\.players).map(\.id))
        return players.filter { !playing.contains($0.id) }
    }

    private var targetID: UUID? {
        guard let drag, let slot = frames.first(where: { $0.value.contains(drag.location) })?.key,
              slottedPlayers.indices.contains(slot)
        else { return nil }
        return slottedPlayers[slot].id
    }

    private var slottedPlayers: [SessionCreationPlayer] {
        round.matches.flatMap(\.players) + restingPlayers
    }

    private var shouldReduceMotion: Bool {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-start-session-preview"), arguments.contains("-reduce-motion-preview") {
            return true
        }
        #endif
        return reduceMotion
    }

    private var settleAnimation: Animation? {
        shouldReduceMotion ? nil : .spring(duration: 0.28, bounce: 0)
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Runda 1 · \(round.matchCount) \(round.matchCount == 1 ? "meč" : "meča")")
                .font(.headline.weight(.bold))
                .padding(.vertical, 11)

            Text("Zadrži i prevuci igrača na drugog da zamene mesta. Ostale runde se prilagođavaju.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.bottom, 12)

            ForEach(Array(round.matches.enumerated()), id: \.offset) { index, match in
                HStack(spacing: 8) {
                    slotPlaceholder(match.players[0], index: index * 2, alignment: .trailing)
                    Text("VS")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                    slotPlaceholder(match.players[1], index: index * 2 + 1, alignment: .leading)
                }
                .padding(.vertical, 8)
                if index < round.matches.count - 1 { Divider() }
            }

            if !restingPlayers.isEmpty {
                Divider()
                HStack(spacing: 12) {
                    Label("Pauzira", systemImage: "pause.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(Array(restingPlayers.enumerated()), id: \.element.id) { index, player in
                        slotPlaceholder(player, index: round.matches.count * 2 + index, alignment: .leading)
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .onPreferenceChange(FirstRoundPlayerFrames.self) { frames = $0 }
        .overlay(alignment: .topLeading) {
            // One stable view per player, independent of the match/side it
            // occupies. Only its position changes when the model swaps players.
            ForEach(players) { player in
                if let slot = slottedPlayers.firstIndex(where: { $0.id == player.id }),
                   let frame = frames[slot] {
                    playerToken(player, slot: slot, frame: frame)
                }
            }
        }
        .coordinateSpace(.named("first-round"))
        .onChange(of: drag?.playerID) { _, playerID in
            isDragging = playerID != nil
        }
        .onChange(of: gestureActive) { _, active in
            // GestureState also resets on system cancellation, not just a drop.
            if !active, drag != nil {
                withAnimation(settleAnimation) { drag = nil }
            }
        }
        .onDisappear {
            drag = nil
            isDragging = false
        }
        .sensoryFeedback(.selection, trigger: drag?.playerID)
        .overlay(alignment: .bottom) { Divider() }
        .padding(.bottom, 22)
        .zIndex(isDragging ? 1 : 0)
    }

    private func slotPlaceholder(_ player: SessionCreationPlayer, index: Int, alignment: HorizontalAlignment) -> some View {
        playerLabel(player, alignment: alignment)
            .hidden()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .background {
                GeometryReader { geometry in
                    Color.clear.preference(
                        key: FirstRoundPlayerFrames.self,
                        value: [index: geometry.frame(in: .named("first-round"))]
                    )
                }
            }
            .accessibilityHidden(true)
    }

    private func playerToken(_ player: SessionCreationPlayer, slot: Int, frame: CGRect) -> some View {
        let lifted = drag?.playerID == player.id
        let targeted = targetID == player.id && !lifted
        let trailing = slot < round.matches.count * 2 && slot.isMultiple(of: 2)
        let center = (lifted ? drag?.center : nil) ?? CGPoint(x: frame.midX, y: frame.midY)

        return playerLabel(player, alignment: trailing ? .trailing : .leading)
            .frame(width: frame.width, height: frame.height)
            .background(GweiloTheme.surface.opacity(lifted ? 1 : 0), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .stroke(
                        drag.map { permitsSwap($0.playerID, player.id) } == false ? GweiloTheme.amber : GweiloTheme.lime,
                        lineWidth: 1.5
                    )
                    .opacity(lifted || targeted ? 1 : 0)
            }
            .shadow(color: .black.opacity(lifted ? 0.3 : 0), radius: 10, y: 5)
            .scaleEffect(lifted && !shouldReduceMotion ? 1.025 : 1)
            .animation(settleAnimation, value: lifted)
            .contentShape(.rect)
            .gesture(
                LongPressGesture(minimumDuration: 0.3)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("first-round")))
                    .updating($gestureActive) { value, state, _ in
                        if case .second(true, _) = value { state = true }
                    }
                    .onChanged { value in
                        if case .second(true, let movement) = value {
                            // Tracking is direct manipulation; never ease toward
                            // the finger. Springs start only when it is released.
                            withTransaction(Transaction(animation: nil)) {
                                drag = DragState(
                                    playerID: player.id,
                                    origin: drag?.origin ?? CGPoint(x: frame.midX, y: frame.midY),
                                    location: movement?.location ?? CGPoint(x: frame.midX, y: frame.midY),
                                    translation: movement?.translation ?? .zero
                                )
                            }
                        }
                    }
                    .onEnded { value in
                        let destination: UUID?
                        if case .second(true, let movement?) = value,
                           let targetSlot = frames.first(where: { $0.value.contains(movement.location) })?.key,
                           slottedPlayers.indices.contains(targetSlot) {
                            destination = slottedPlayers[targetSlot].id
                        } else {
                            destination = nil
                        }
                        withAnimation(settleAnimation) {
                            drag = nil
                            if let destination, destination != player.id {
                                swapPlayers(player.id, destination)
                            }
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(player.name + (restingPlayers.contains(player) ? ", pauzira" : ""))
            .accessibilityHint("Prevuci na drugog igrača da zamene mesta u prvoj rundi")
            .accessibilityActions {
                ForEach(players.filter { $0.id != player.id && permitsSwap(player.id, $0.id) }) { other in
                    Button("Zameni sa \(other.name)") {
                        withAnimation(settleAnimation) { swapPlayers(player.id, other.id) }
                    }
                }
            }
            .accessibilitySortPriority(Double(players.count - slot))
            .position(center)
            .zIndex(lifted ? 2 : targeted ? 1 : 0)
    }

    private func playerLabel(_ player: SessionCreationPlayer, alignment: HorizontalAlignment) -> some View {
        FirstRoundPlayerLabelLayout(trailing: alignment == .trailing) {
            PlayerIdentityAvatar(
                name: player.name,
                initials: player.initials,
                avatarURL: player.avatarURL,
                size: 30
            )
            playerName(player)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: alignment == .trailing ? .trailing : .leading)
    }

    private func playerName(_ player: SessionCreationPlayer) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(player.name)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
            if player.isPlaceholder {
                Text("Bez ELO-a").font(.caption2).foregroundStyle(.orange)
            }
        }
    }

    private func permitsSwap(_ source: UUID, _ target: UUID) -> Bool {
        round.matches.allSatisfy { match in
            let ids = Set(match.players.map { player in
                player.id == source ? target : player.id == target ? source : player.id
            })
            return !forbiddenMatchups.contains(ids)
        }
    }
}

private struct ScheduleRoundCard: View {
    let round: SessionScheduleRound
    let reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Runda \(round.roundNumber)")
                    .font(.headline.weight(.bold))

                if round.isDynamic == true {
                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text("zavisi od rezultata")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(GweiloTheme.amber)
                } else {
                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text("\(round.matchCount) \(matchCountLabel)")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)

            if round.isDynamic == true {
                DynamicRoundExplanation(roundNumber: round.roundNumber)
                    .padding(.bottom, 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(round.matches.enumerated()), id: \.offset) {
                        index,
                        match in
                        ScheduleMatchSlot(
                            match: match,
                            animationDelay: Double(index) * 0.025,
                            reduceMotion: reduceMotion
                        )

                        if index < round.matches.count - 1 {
                            Divider()
                        }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            Divider()
        }
        .padding(.bottom, 22)
        .accessibilityElement(children: .combine)
    }

    private var matchCountLabel: String {
        round.matchCount == 1 ? "meč" : "meča"
    }
}

private struct DynamicRoundExplanation: View {
    let roundNumber: Int

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.subheadline.weight(.bold))
                .multilineTextAlignment(.center)

            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity)
    }

    private var title: String {
        roundNumber == 6
            ? "Parovi se određuju nakon 5. runde"
            : "Parovi se određuju nakon 6. runde"
    }

    private var detail: String {
        if roundNumber == 6 {
            return "Pobednički dubl ostaje zajedno protiv singl para. Poraženi igraju međusobni singl."
        }
        return "Poraženi dubl igra protiv singl para. Pobednički tim igra međusobni singl."
    }
}

private struct ScheduleMatchSlot: View {
    let match: SessionScheduleMatch
    let animationDelay: Double
    let reduceMotion: Bool

    var body: some View {
        ZStack {
            ScheduleMatchCard(match: match)
                .id(match)
                .transition(.opacity)
        }
        .animation(
            reduceMotion
                ? nil
                : .easeOut(duration: 0.18).delay(animationDelay),
            value: match
        )
    }
}

private struct ScheduleMatchCard: View {
    let match: SessionScheduleMatch

    var body: some View {
        VStack(spacing: 8) {
            if match.players.contains(where: \.isPlaceholder) {
                Label("Bez ELO-a", systemImage: "person.crop.circle.badge.clock")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                MatchSide(players: firstSide, alignment: .trailing)

                Text("VS")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)

                MatchSide(players: secondSide, alignment: .leading)
            }
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "\(match.type == .doubles ? "Dubl" : "Singl"), "
                + "\(sideName(firstSide)) protiv \(sideName(secondSide))"
        )
    }

    private var firstSide: [SessionCreationPlayer] {
        match.type == .doubles
            ? Array(match.players.prefix(2))
            : Array(match.players.prefix(1))
    }

    private var secondSide: [SessionCreationPlayer] {
        match.type == .doubles
            ? Array(match.players.dropFirst(2).prefix(2))
            : Array(match.players.dropFirst(1).prefix(1))
    }

    private func sideName(_ players: [SessionCreationPlayer]) -> String {
        players.map(\.name).joined(separator: " i ")
    }
}

private struct MatchSide: View {
    let players: [SessionCreationPlayer]
    let alignment: HorizontalAlignment

    var body: some View {
        HStack(spacing: 7) {
            if alignment == .trailing {
                playerNames
                playerAvatars
            } else {
                playerAvatars
                playerNames
            }
        }
        .frame(
            maxWidth: .infinity,
            alignment: alignment == .trailing ? .trailing : .leading
        )
    }

    private var playerNames: some View {
        Text(players.map(\.name).joined(separator: " i "))
            .font(.caption.weight(.semibold))
            .multilineTextAlignment(
                alignment == .trailing ? .trailing : .leading
            )
            .lineLimit(2)
            .minimumScaleFactor(0.8)
    }

    private var playerAvatars: some View {
        HStack(spacing: -7) {
            ForEach(players) { player in
                PlayerIdentityAvatar(
                    name: player.name,
                    initials: player.initials,
                    avatarURL: player.avatarURL,
                    size: 30
                )
                .overlay {
                    Circle().stroke(
                        GweiloTheme.background,
                        lineWidth: 1.5
                    )
                }
            }
        }
    }
}

private struct SessionCreationFooter: View {
    let title: String
    let isWorking: Bool
    let isEnabled: Bool
    let usesColumns: Bool
    let action: () -> Void

    var body: some View {
        SessionActionButton(title: title, isWorking: isWorking, action: action)
            .disabled(!isEnabled || isWorking)
            .frame(maxWidth: usesColumns ? 320 : 400)
            .frame(maxWidth: .infinity, alignment: usesColumns ? .trailing : .center)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
    }
}
