import SwiftUI

struct HomeView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let dataStore: AppDataStore
    @State private var navigationPath = NavigationPath()

    private enum Destination: Hashable {
        case startSession
    }

    private var topSinglesPlayers: [RankingEntry] {
        dataStore.topThreeSinglesPlayers
    }

    private var currentUserStanding: (rank: Int, player: RankingEntry)? {
        dataStore.singlesRankings.enumerated().first {
            $0.element.id == dataStore.currentUserID
        }
        .map { (rank: $0.offset + 1, player: $0.element) }
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            ZStack {
                ArenaBackground()

                GeometryReader { geometry in
                    let usesUnfoldedLayout = shouldUseUnfoldedLayout(
                        width: geometry.size.width
                    )

                    ScrollView {
                        Group {
                            if usesUnfoldedLayout {
                                unfoldedContent(width: geometry.size.width)
                                    .transition(.opacity.combined(with: .scale(scale: 0.985)))
                            } else {
                                compactContent
                                    .transition(.opacity)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 40)
                        .animation(
                            .snappy(duration: 0.34, extraBounce: 0),
                            value: usesUnfoldedLayout
                        )
                    }
                    .refreshable {
                        await dataStore.loadHome(forceRefresh: true)
                    }
                    .scrollIndicators(.hidden)
                    .floatingTabBarAccessory(
                        isPresented: dataStore.canStartNewSession,
                        animatesPresentation: true
                    ) {
                        HomeStartSessionButton(action: startSession)
                    }
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: SessionSummary.self) { session in
                SessionDetailView(
                    session: session,
                    dataStore: dataStore
                )
            }
            .navigationDestination(for: RankingEntry.self) { player in
                PlayerProfileView(
                    player: player,
                    dataStore: dataStore
                )
            }
            .navigationDestination(for: Destination.self) { _ in
                StartSessionView(dataStore: dataStore) { session in
                    navigationPath.removeLast()
                    navigationPath.append(session)
                }
            }
        }
    }

    private func shouldUseUnfoldedLayout(width: CGFloat) -> Bool {
        horizontalSizeClass == .regular && width >= 680
            && !dynamicTypeSize.isAccessibilitySize
    }

    private var compactContent: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            HomeHeader(
                greetingName: dataStore.currentUserGreetingName,
                lastSessionDelta: dataStore.currentUserLatestSessionDelta,
                lastSessionFormScore:
                    dataStore.currentUserLatestSessionFormScore
            )

            VStack(alignment: .leading, spacing: -10) {
                rankingsContent

                if let standing = currentUserStanding {
                    MyStandingSection(
                        player: standing.player,
                        rank: standing.rank,
                        history: dataStore.currentUserEloHistory
                    )
                    .zIndex(1)
                }
            }

            rankingsErrorContent
            missionsContent()
            recentSessionsContent()
            generalErrorContent
        }
    }

    private func unfoldedContent(width: CGFloat) -> some View {
        let contentWidth = min(width - 40, 1_100)
        let cardWidth = (contentWidth - 12) / 2

        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .bottom, spacing: 32) {
                VStack(alignment: .leading, spacing: 12) {
                    HomeHeader(
                        greetingName: dataStore.currentUserGreetingName,
                        lastSessionDelta: dataStore.currentUserLatestSessionDelta,
                        lastSessionFormScore:
                            dataStore.currentUserLatestSessionFormScore,
                        isUnfolded: true
                    )

                    if let standing = currentUserStanding {
                        MyStandingSection(
                            player: standing.player,
                            rank: standing.rank,
                            history: dataStore.currentUserEloHistory,
                            isUnfolded: true
                        )
                    }
                }
                .frame(width: (contentWidth - 32) * 0.46, alignment: .leading)

                rankingsContent
                    .frame(maxWidth: .infinity, alignment: .bottom)
            }

            rankingsErrorContent

            VStack(alignment: .leading, spacing: 10) {
                Divider().overlay(GweiloTheme.hairline)
                missionsContent(cardWidth: cardWidth)
            }

            VStack(alignment: .leading, spacing: 10) {
                Divider().overlay(GweiloTheme.hairline)
                recentSessionsContent(cardWidth: cardWidth)
            }

            generalErrorContent
        }
        .frame(width: contentWidth, alignment: .topLeading)
        .frame(maxWidth: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var rankingsContent: some View {
        if !dataStore.hasLoadedRankings {
            if dataStore.rankingsErrorMessage == nil {
                ProgressView("Učitavam tabelu…")
                    .frame(maxWidth: .infinity, minHeight: 180)
            }
        } else {
            TopThreeStandings(players: topSinglesPlayers)
        }
    }

    @ViewBuilder
    private var rankingsErrorContent: some View {
        if let message = dataStore.rankingsErrorMessage {
            DataErrorNotice(message: message, retry: retryHome)
        }
    }

    @ViewBuilder
    private func missionsContent(cardWidth: CGFloat? = nil) -> some View {
        if let snapshot = dataStore.missionSnapshot,
           !snapshot.missions.isEmpty {
            RivalryMissionsSection(snapshot: snapshot, cardWidth: cardWidth)
        } else if dataStore.isMissionsLoading && !dataStore.hasLoadedMissions {
            ProgressView("Učitavam misije…")
                .frame(maxWidth: .infinity, minHeight: 120)
        }

        if let errorMessage = dataStore.missionsErrorMessage {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeading(title: "Moje misije")
                DataErrorNotice(
                    message: errorMessage,
                    retry: retryMissions
                )
            }
        }
    }

    @ViewBuilder
    private func recentSessionsContent(cardWidth: CGFloat? = nil) -> some View {
        if !dataStore.recentCompletedSessions.isEmpty {
            RecentSessionsSection(
                sessions: dataStore.recentCompletedSessions,
                rankings: dataStore.singlesRankings,
                cardWidth: cardWidth
            )
        } else if !dataStore.hasLoadedSessions
                    && dataStore.sessionsErrorMessage == nil {
            ProgressView("Učitavam poslednje sesije…")
                .frame(maxWidth: .infinity, minHeight: 90)
        }

        if let message = dataStore.sessionsErrorMessage {
            DataErrorNotice(message: message, retry: retryHome)
        }
    }

    @ViewBuilder
    private var generalErrorContent: some View {
        if let errorMessage = dataStore.errorMessage,
           dataStore.rankingsErrorMessage == nil,
           dataStore.sessionsErrorMessage == nil {
            DataErrorNotice(message: errorMessage, retry: retryHome)
        }
    }

    private func retryHome() {
        Task { await dataStore.loadHome(forceRefresh: true) }
    }

    private func retryMissions() {
        Task { await dataStore.loadMissions(forceRefresh: true) }
    }

    private func startSession() {
        navigationPath.append(Destination.startSession)
    }
}

struct HomeEloTrendPoint: Hashable, Sendable {
    let elo: Double
    let delta: Double?
}

struct HomeEloTrend: Equatable, Sendable {
    let points: [HomeEloTrendPoint]
    let matchCount: Int
    let sessionCount: Int?

    private enum SessionKey: Hashable {
        case identifier(UUID)
        case date(Date)
    }

    var delta: Int? {
        guard points.count > 1,
              let first = points.first,
              let last = points.last else {
            return nil
        }
        return Int((last.elo - first.elo).rounded())
    }

    var rangeLabel: String {
        guard matchCount > 0 else { return "JOŠ NEMA ELO ISTORIJE" }

        if let sessionCount, sessionCount > 0 {
            let sessionLabel = switch sessionCount {
            case 1: "POSLEDNJI TERMIN"
            case 2...4: "POSLEDNJA \(sessionCount) TERMINA"
            default: "POSLEDNJIH \(sessionCount) TERMINA"
            }
            return "\(sessionLabel) · \(matchCount) \(matchNoun(for: matchCount))"
        }

        return matchCount == 1
            ? "POSLEDNJA ELO PROMENA"
            : "POSLEDNJIH \(matchCount) ELO PROMENA"
    }

    static func make(
        player: RankingEntry,
        history: PlayerEloHistory?,
        maximumSessionCount: Int = 8
    ) -> HomeEloTrend {
        let availableHistoryPoints = (history?.points ?? [])
            .filter { $0.match > 0 }
        var selectedSessionKeys = Set<SessionKey>()
        var reversedHistoryPoints: [PlayerEloHistoryPoint] = []

        for point in availableHistoryPoints.reversed() {
            let sessionKey = point.sessionID.map(SessionKey.identifier)
                ?? .date(point.date)
            if !selectedSessionKeys.contains(sessionKey),
               selectedSessionKeys.count >= maximumSessionCount {
                break
            }
            selectedSessionKeys.insert(sessionKey)
            reversedHistoryPoints.append(point)
        }

        let historyPoints = reversedHistoryPoints.reversed()

        if let first = historyPoints.first {
            let baseline = first.elo - (first.delta ?? 0)
            return HomeEloTrend(
                points: [HomeEloTrendPoint(elo: baseline, delta: nil)]
                    + historyPoints.map {
                        HomeEloTrendPoint(elo: $0.elo, delta: $0.delta)
                    },
                matchCount: historyPoints.count,
                sessionCount: selectedSessionKeys.count
            )
        }

        let deltas = player.recentForm
        guard !deltas.isEmpty else {
            return HomeEloTrend(
                points: [HomeEloTrendPoint(elo: Double(player.elo), delta: nil)],
                matchCount: 0,
                sessionCount: nil
            )
        }

        var earlierElo = Double(player.elo)
        var points = [HomeEloTrendPoint(
            elo: Double(player.elo),
            delta: deltas.last
        )]
        for delta in deltas.reversed() {
            earlierElo -= delta
            points.insert(
                HomeEloTrendPoint(elo: earlierElo, delta: nil),
                at: 0
            )
        }
        for index in deltas.indices {
            points[index + 1] = HomeEloTrendPoint(
                elo: points[index + 1].elo,
                delta: deltas[index]
            )
        }

        return HomeEloTrend(
            points: points,
            matchCount: deltas.count,
            sessionCount: nil
        )
    }

    private func matchNoun(for count: Int) -> String {
        let finalTwoDigits = count % 100
        if 11...14 ~= finalTwoDigits {
            return "MEČEVA"
        }
        switch count % 10 {
        case 1: return "MEČ"
        case 2...4: return "MEČA"
        default: return "MEČEVA"
        }
    }
}

private struct MyStandingSection: View {
    let player: RankingEntry
    let rank: Int
    let history: PlayerEloHistory?
    var isUnfolded = false

    private var trend: HomeEloTrend {
        HomeEloTrend.make(player: player, history: history)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Moja pozicija")

            NavigationLink(value: player) {
                MyStandingSummary(
                    player: player,
                    rank: rank,
                    trend: trend,
                    isUnfolded: isUnfolded
                )
            }
            .buttonStyle(ResponsiveButtonStyle())
        }
        .accessibilityElement(children: .contain)
    }
}

private struct MyStandingSummary: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let player: RankingEntry
    let rank: Int
    let trend: HomeEloTrend
    var isUnfolded = false

    private var trendColor: Color {
        switch EloPerformanceBand(delta: trend.delta.map(Double.init)) {
        case .gain: GweiloTheme.lime
        case .steady: GweiloTheme.amber
        case .loss: GweiloTheme.coral
        }
    }

    private var trendText: String {
        guard let delta = trend.delta else { return "—" }
        return delta > 0 ? "+\(delta)" : "\(delta)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isUnfolded ? 8 : 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("#\(rank)")
                    .font(
                        GweiloTheme.headingFont(
                            size: 20,
                            relativeTo: .headline
                        )
                        .monospacedDigit()
                    )
                    .foregroundStyle(GweiloTheme.lime)

                Text("MESTO")
                    .font(
                        GweiloTheme.labelFont(
                            size: 10,
                            relativeTo: .caption2
                        )
                    )
                    .tracking(1)
                    .foregroundStyle(GweiloTheme.muted)

                Spacer()

                Text(trendText)
                    .font(.caption.monospacedDigit().weight(.black))
                    .foregroundStyle(trendColor)
                    .contentTransition(.opacity)
                    .animation(.easeInOut(duration: reduceMotion ? 0.15 : 0.24), value: trend.delta)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(GweiloTheme.muted)
            }

            HStack(alignment: .bottom, spacing: 18) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(
                        player.elo.formatted(
                            .number.grouping(.never)
                        )
                    )
                        .font(
                            GweiloTheme.displayFont(
                                size: 40,
                                relativeTo: .largeTitle
                            )
                            .monospacedDigit()
                        )
                        .foregroundStyle(GweiloTheme.bone)

                    Text("ELO")
                        .font(
                            GweiloTheme.labelFont(
                                size: 10,
                                relativeTo: .caption2
                            )
                        )
                        .tracking(1.2)
                        .foregroundStyle(GweiloTheme.accentBright)
                }

                ZStack {
                    // Canvas redraws are not interpolated by SwiftUI. Keep the
                    // outgoing drawing alive while the new, accurate data fades in.
                    HomeEloSparkline(points: trend.points)
                        .id(trend.points)
                        .transition(.opacity)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .padding(.bottom, 2)
                .animation(.easeInOut(duration: reduceMotion ? 0.15 : 0.24), value: trend.points)
            }

            Text(trend.rangeLabel)
                .font(
                    GweiloTheme.labelFont(
                        size: 9,
                        relativeTo: .caption2
                    )
                )
                .tracking(1)
                .foregroundStyle(GweiloTheme.muted)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: reduceMotion ? 0.15 : 0.24), value: trend.rangeLabel)
        }
        .padding(.vertical, isUnfolded ? 10 : 16)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(GweiloTheme.hairline)
                .frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(GweiloTheme.hairline)
                .frame(height: 1)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "Moja pozicija, mesto \(rank), \(player.elo) Elo, "
                + "trend \(trendText), \(trend.rangeLabel.lowercased())"
        )
        .accessibilityHint("Otvara tvoj profil igrača")
    }
}

private struct HomeEloSparkline: View {
    let points: [HomeEloTrendPoint]

    var body: some View {
        Canvas { context, size in
            let plotPoints = plotPoints(in: size)
            guard plotPoints.count > 1 else { return }

            let guideY = size.height / 2
            var guide = Path()
            guide.move(to: CGPoint(x: 0, y: guideY))
            guide.addLine(to: CGPoint(x: size.width, y: guideY))
            context.stroke(
                guide,
                with: .color(GweiloTheme.bone.opacity(0.08)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 4])
            )

            for index in 0..<(plotPoints.count - 1) {
                let previous = index > 0 ? plotPoints[index - 1] : plotPoints[index]
                let current = plotPoints[index]
                let next = plotPoints[index + 1]
                let following = index + 2 < plotPoints.count
                    ? plotPoints[index + 2]
                    : next
                let drawingRect = CGRect(origin: .zero, size: size)
                    .insetBy(dx: 2, dy: 3)
                let firstControl = clamped(
                    CGPoint(
                        x: current.x + ((next.x - previous.x) / 6),
                        y: current.y + ((next.y - previous.y) / 6)
                    ),
                    to: drawingRect
                )
                let secondControl = clamped(
                    CGPoint(
                        x: next.x - ((following.x - current.x) / 6),
                        y: next.y - ((following.y - current.y) / 6)
                    ),
                    to: drawingRect
                )
                var segment = Path()
                segment.move(to: current)
                segment.addCurve(
                    to: next,
                    control1: firstControl,
                    control2: secondControl
                )
                context.stroke(
                    segment,
                    with: .color(color(for: points[index + 1].delta)),
                    style: StrokeStyle(
                        lineWidth: 3,
                        lineCap: .round,
                        lineJoin: .round
                    )
                )
            }

            if let endpoint = plotPoints.last {
                let dot = CGRect(
                    x: endpoint.x - 3.5,
                    y: endpoint.y - 3.5,
                    width: 7,
                    height: 7
                )
                context.fill(Path(ellipseIn: dot), with: .color(GweiloTheme.bone))
            }
        }
        .accessibilityHidden(true)
    }

    private func plotPoints(in size: CGSize) -> [CGPoint] {
        let values = points.map(\.elo)
        guard values.count > 1,
              let minimum = values.min(),
              let maximum = values.max() else {
            return []
        }

        let drawingRect = CGRect(origin: .zero, size: size)
            .insetBy(dx: 3.5, dy: 4)
        let valueRange = max(maximum - minimum, 1)
        let horizontalStep = drawingRect.width / CGFloat(values.count - 1)

        return values.enumerated().map { index, value in
            let x = drawingRect.minX + (CGFloat(index) * horizontalStep)
            let normalizedValue = CGFloat(value - minimum) / CGFloat(valueRange)
            let y = drawingRect.maxY - (normalizedValue * drawingRect.height)
            return CGPoint(x: x, y: y)
        }
    }

    private func color(for delta: Double?) -> Color {
        switch EloPerformanceBand(delta: delta) {
        case .gain: GweiloTheme.lime
        case .steady: GweiloTheme.amber
        case .loss: GweiloTheme.coral
        }
    }

    private func clamped(_ point: CGPoint, to rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(point.x, rect.minX), rect.maxX),
            y: min(max(point.y, rect.minY), rect.maxY)
        )
    }
}

struct DataErrorNotice: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "arrow.clockwise.circle")
                .foregroundStyle(GweiloTheme.coral)

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Spacer(minLength: 4)

            Button("Pokušaj ponovo", action: retry)
                .font(.footnote.weight(.bold))
        }
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            Divider()
        }
    }
}

private struct HomeHeader: View {
    let greetingName: String
    let lastSessionDelta: Double?
    let lastSessionFormScore: Double?
    var isUnfolded = false

    var body: some View {
        HStack(alignment: .top) {
            HomeGreeting(name: greetingName, headingSize: isUnfolded ? 36 : 40)

            Spacer()

            LastSessionMascot(
                delta: lastSessionDelta,
                formScore: lastSessionFormScore
            )
            .scaleEffect(isUnfolded ? 0.75 : 1, anchor: .topTrailing)
            .frame(
                width: isUnfolded ? 66 : 88,
                height: isUnfolded ? 66 : 88,
                alignment: .topTrailing
            )
        }
        .padding(.top, isUnfolded ? 10 : 18)
    }
}

private struct HomeGreeting: View {
    let name: String
    var headingSize: CGFloat = 40

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("GWEILO NOVI SAD")
                .font(
                    GweiloTheme.labelFont(
                        size: 12,
                        relativeTo: .caption
                    )
                )
                .tracking(2.2)
                .foregroundStyle(GweiloTheme.lime)

            Text("Poy \(name)")
                .font(
                    GweiloTheme.headingFont(
                        size: headingSize,
                        relativeTo: .largeTitle
                    )
                )
                .textCase(.uppercase)
                .tracking(0.2)
        }
    }
}

private struct LastSessionMascot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isActiveAppTab) private var isActiveAppTab
    @Environment(\.scenePhase) private var scenePhase
    let delta: Double?
    let formScore: Double?

    private var outcome: MatchOutcome {
        let resolvedFormScore = formScore
            ?? delta.map(FormPerformanceScore.fallback(for:))
        return switch EloPerformanceBand(formScore: resolvedFormScore) {
        case .gain: .win
        case .steady: .draw
        case .loss: .loss
        }
    }

    private var deltaText: String? {
        guard let delta else { return nil }
        let rounded = Int(delta.rounded())
        return rounded > 0 ? "+\(rounded)" : "\(rounded)"
    }

    private var videoResourceName: String {
        switch outcome {
        case .win: "MatchResultWin"
        case .draw: "MatchResultDraw"
        case .loss: "MatchResultLoss"
        }
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if reduceMotion {
                MatchOutcomeArtwork(outcome: outcome, size: 124)
            } else {
                LoopingBundleVideo(
                    resourceName: videoResourceName,
                    isPlaying: scenePhase == .active && isActiveAppTab
                )
                .frame(width: 124, height: 124)
                .blendMode(.screen)
                .allowsHitTesting(false)
            }

            if let deltaText {
                Text(deltaText)
                    .font(.caption2.monospacedDigit().weight(.black))
                    .foregroundStyle(GweiloTheme.background)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(outcome.color, in: .capsule)
                    .offset(x: 1, y: 2)
            }
        }
        .frame(width: 88, height: 88, alignment: .topTrailing)
        .offset(y: -6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            deltaText.map {
                "\(outcome.label), \($0) Elo na poslednjem terminu"
            } ?? "Nema učinka sa poslednjeg termina"
        )
    }
}

private struct HomeStartSessionButton: View {
    let action: () -> Void

    var body: some View {
        SessionActionButton(title: "Pokreni novi termin", action: action)
            .accessibilityHint("Otvara izbor igrača i raspored")
    }
}

private struct TopThreeStandings: View {
    let players: [RankingEntry]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if players.isEmpty {
                Text("Još nema kvalifikovanih igrača u singl statistici.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(podiumPlacements, id: \.player.id) { placement in
                        NavigationLink(value: placement.player) {
                            PodiumPlayer(
                                rank: placement.rank,
                                player: placement.player
                            )
                        }
                        .buttonStyle(ResponsiveButtonStyle())
                    }
                }
                .padding(.top, 34)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var podiumPlacements: [(rank: Int, player: RankingEntry)] {
        let rankedPlayers = players.prefix(3).enumerated().map {
            (rank: $0.offset + 1, player: $0.element)
        }
        guard rankedPlayers.count == 3 else {
            return rankedPlayers
        }
        return [rankedPlayers[1], rankedPlayers[0], rankedPlayers[2]]
    }
}

private struct PodiumPlayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isActiveAppTab) private var isActiveAppTab
    @Environment(\.scenePhase) private var scenePhase
    let rank: Int
    let player: RankingEntry

    private var accent: Color {
        switch rank {
        case 1: GweiloTheme.rankGold
        case 2: GweiloTheme.rankSilver
        default: GweiloTheme.rankBronze
        }
    }

    private var avatarSize: CGFloat {
        rank == 1 ? 58 : 48
    }

    private var podiumHeight: CGFloat {
        return switch rank {
        case 1: 88
        case 2: 64
        default: 48
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                PlayerIdentityAvatar(
                    name: player.name,
                    initials: player.initials,
                    avatarURL: player.avatarURL,
                    size: avatarSize,
                    showsBorder: rank != 1
                )
                .overlay {
                    if rank != 1 {
                        Circle()
                            .stroke(
                            GweiloTheme.bone.opacity(0.28),
                            lineWidth: 1
                        )
                    }
                }

                if rank == 1 && !reduceMotion {
                    LoopingBundleVideo(
                        resourceName: "PodiumGoldFrame",
                        isPlaying: scenePhase == .active && isActiveAppTab,
                        videoGravity: .resizeAspect
                    )
                    .frame(width: 132, height: 176)
                    .offset(y: -39)
                    .blendMode(.screen)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .frame(width: avatarSize, height: avatarSize)

            Text(player.name)
                .font(.caption.weight(.bold))
                .foregroundStyle(GweiloTheme.bone)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            GweiloTheme.raisedSurface.opacity(0.88),
                            GweiloTheme.background.opacity(0.96)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(height: podiumHeight)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(accent)
                        .frame(height: 2)
                }
                .overlay(alignment: .top) {
                    Text(
                        player.elo.formatted(
                            .number.grouping(.never)
                        )
                    )
                        .font(.caption.monospacedDigit().weight(.black))
                        .foregroundStyle(GweiloTheme.bone)
                        .padding(.top, 11)
                }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mesto \(rank), \(player.name), \(player.elo) Elo")
        .accessibilityHint("Otvara profil igrača")
    }
}

struct TopThreePreviewScreen: View {
    private enum PreviewTab: Hashable {
        case home
        case sessions
        case rankings
        case more
    }

    @State private var selectedTab = PreviewTab.home
    @State private var showsAvailableSession = false
    @State private var detailedHistory: PlayerEloHistory?
    private let players = [
        RankingEntry(
            id: UUID(),
            name: "Ivan",
            avatarURL: nil,
            elo: 1_718,
            matches: 219,
            wins: 132,
            losses: 77,
            draws: 10,
            rankDays: nil,
            recentForm: [14, -7, 24, 13, 6, 8]
        ),
        RankingEntry(
            id: UUID(),
            name: "Gara",
            avatarURL: nil,
            elo: 1_626,
            matches: 138,
            wins: 75,
            losses: 54,
            draws: 9,
            rankDays: nil
        ),
        RankingEntry(
            id: UUID(),
            name: "Leo",
            avatarURL: nil,
            elo: 1_624,
            matches: 110,
            wins: 69,
            losses: 30,
            draws: 11,
            rankDays: nil
        )
    ]

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab("Početna", systemImage: "house.fill", value: PreviewTab.home) {
                homePreview
            }

            Tab("Termini", systemImage: "figure.table.tennis", value: PreviewTab.sessions) {
                ArenaBackground()
            }

            Tab("Statistika", systemImage: "trophy.fill", value: PreviewTab.rankings) {
                ArenaBackground()
            }

            Tab("Više", systemImage: "ellipsis", value: PreviewTab.more) {
                ArenaBackground()
            }
        }
        .tint(GweiloTheme.accent)
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-home-motion-preview") else { return }
            do {
                try await Task.sleep(for: .seconds(2))
                showsAvailableSession = true
                try await Task.sleep(for: .seconds(1))
                let values: [Double] = [1650, 1640, 1664, 1670, 1658, 1685, 1691, 1705, 1690, 1710, 1703, 1718]
                detailedHistory = PlayerEloHistory(
                    points: values.enumerated().map { index, elo in
                        PlayerEloHistoryPoint(
                            match: index + 1, elo: elo,
                            date: Date(timeIntervalSince1970: Double(index / 3) * 86400),
                            opponent: "Preview", delta: elo - (index == 0 ? 1645 : values[index - 1])
                        )
                    },
                    currentElo: 1718
                )
            } catch { }
        }
    }

    private var homePreview: some View {
        NavigationStack {
            ZStack {
                ArenaBackground()

                GeometryReader { geometry in
                    let usesUnfoldedLayout = geometry.size.width >= 680

                    ScrollView {
                        Group {
                            if usesUnfoldedLayout {
                                VStack(alignment: .leading, spacing: 26) {
                                    HomeHeader(
                                        greetingName: "Ivane",
                                        lastSessionDelta: 12,
                                        lastSessionFormScore: 1
                                    )

                                    VStack(alignment: .leading, spacing: -10) {
                                        TopThreeStandings(players: players)
                                        MyStandingSection(
                                            player: players[0],
                                            rank: 1,
                                            history: detailedHistory
                                        )
                                        .zIndex(1)
                                    }
                                }
                                .frame(
                                    maxWidth: min(geometry.size.width - 40, 820),
                                    alignment: .topLeading
                                )
                                .frame(maxWidth: .infinity, alignment: .top)
                            } else {
                                VStack(alignment: .leading, spacing: 30) {
                                    HomeHeader(
                                        greetingName: "Ivane",
                                        lastSessionDelta: 12,
                                        lastSessionFormScore: 1
                                    )
                                    VStack(alignment: .leading, spacing: -10) {
                                        TopThreeStandings(players: players)
                                        MyStandingSection(
                                            player: players[0],
                                            rank: 1,
                                            history: detailedHistory
                                        )
                                        .zIndex(1)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 40)
                        .animation(
                            .snappy(duration: 0.34, extraBounce: 0),
                            value: usesUnfoldedLayout
                        )
                    }
                    .scrollIndicators(.hidden)
                    .floatingTabBarAccessory(
                        isPresented: showsAvailableSession,
                        animatesPresentation: true
                    ) {
                        HomeStartSessionButton(action: {})
                    }
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
    }
}

private struct RecentSessionsSection: View {
    let sessions: [SessionSummary]
    let rankings: [RankingEntry]
    var cardWidth: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Poslednji termini")

            GweiloCardCarousel(itemCount: sessions.count) {
                ForEach(
                    Array(sessions.enumerated()),
                    id: \.element.id
                ) { index, session in
                    CompletedSessionCard(
                        session: session,
                        rankings: rankings,
                        presentation: .compact
                    )
                        .containerRelativeFrame(.horizontal) { length, _ in
                            cardWidth ?? min(length * 0.72, 272)
                        }
                        .id(index)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct SectionHeading: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(
                GweiloTheme.labelFont(
                    size: 12,
                    relativeTo: .caption
                )
            )
            .tracking(1.8)
            .foregroundStyle(GweiloTheme.accentBright)
    }
}

struct ResponsiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .animation(.smooth(duration: 0.12), value: configuration.isPressed)
            .sensoryFeedback(
                .impact(weight: .light, intensity: 0.55),
                trigger: configuration.isPressed
            ) { wasPressed, isPressed in
                !wasPressed && isPressed
            }
    }
}
