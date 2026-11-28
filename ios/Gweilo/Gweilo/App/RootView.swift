import SwiftUI
import Network
import Observation

@Observable
@MainActor
private final class ConnectivityMonitor {
    private(set) var isConnected: Bool?

    @ObservationIgnored
    private let monitor = NWPathMonitor()
    @ObservationIgnored
    private let queue = DispatchQueue(
        label: "com.ivantomicic.gweilo.connectivity"
    )

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let isConnected = path.status == .satisfied
            Task { @MainActor [weak self] in
                self?.isConnected = isConnected
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}

private struct AppLoadIdentity: Hashable {
    let userID: UUID?
    let isRestoringSession: Bool
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var authStore = AuthStore()
    @State private var appDataStore: AppDataStore?
    @State private var pushNotifications = PushNotificationManager.shared
    @State private var connectivity = ConnectivityMonitor()

    var body: some View {
        Group {
            if isRankingsPreview {
                RankingsPreviewScreen()
            } else if isChartScrubPreview {
                ChartScrubPreviewScreen()
            } else if isTopThreePreview {
                TopThreePreviewScreen()
            } else if isSettingsPreview {
                NavigationStack {
                    SettingsView()
                }
            } else if isRulesPreview {
                NavigationStack {
                    RulesView()
                }
            } else if isStartSessionPreview {
                StartSessionPreviewScreen()
            } else if isDoublesTeamProfilePreview {
                DoublesTeamProfilePreviewScreen()
            } else if isRecentResultsPreview {
                RecentResultsPreviewScreen()
            } else if isPlayerProfilePreview {
                PlayerProfilePreviewScreen()
            } else if isScoreEntryPreview {
                ScoreEntryPreviewScreen()
            } else if isSessionDetailPreview {
                SessionDetailPreviewScreen()
            } else if authStore.isRestoringSession {
                GweiloLoadingView("Vraćam tvoj klub…", size: 172)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ArenaBackground())
            } else if authStore.session == nil {
                SignInView(authStore: authStore)
            } else if let appDataStore,
                      appDataStore.currentUserID == authStore.session?.user.id {
                MainTabView(
                    dataStore: appDataStore,
                    authStore: authStore,
                    pushNotifications: pushNotifications
                )
                .id(appDataStore.currentUserID)
            } else {
                GweiloLoadingView("Učitavam tvoj klub…", size: 172)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ArenaBackground())
            }
        }
        .task(id: appLoadIdentity) {
            guard
                !authStore.isRestoringSession,
                let session = authStore.session,
                let configuration = authStore.configuration
            else {
                appDataStore?.deactivate()
                appDataStore = nil
                pushNotifications.clearConfiguration()
                return
            }

            let store: AppDataStore
            if let appDataStore, appDataStore.currentUserID == session.user.id {
                appDataStore.updateSession(session)
                store = appDataStore
            } else {
                appDataStore?.deactivate()
                store = AppDataStore(
                    configuration: configuration,
                    session: session,
                    requestExecutor: authStore.requestExecutor(for: session.user.id)
                )
                appDataStore = store
            }

            await store.loadHome()
        }
        .task {
            await authStore.restoreSession()
        }
        .onChange(of: authStore.session?.accessToken) { _, _ in
            guard let session = authStore.session,
                  let configuration = authStore.configuration else { return }
            appDataStore?.updateSession(session)
            pushNotifications.updateAccessToken(configuration: configuration, session: session)
        }
        .task(id: authStore.session?.accessToken) {
            guard scenePhase == .active, needsHomeRecovery,
                  let store = appDataStore,
                  store.currentUserID == authStore.session?.user.id else { return }
            // A later successful auth refresh recovers failed sections without
            // resetting navigation or reloading an already healthy homepage.
            await store.loadHome(forceRefresh: true)
        }
        .task(id: lifecycleIdentity) {
            guard scenePhase == .active, !authStore.isRestoringSession,
                  let session = authStore.session,
                  let configuration = authStore.configuration else { return }
            async let refreshTimer: Void = authStore.refreshBeforeExpiry()
            if connectivity.isConnected != false {
                await authStore.refreshIfNeeded()
                guard !Task.isCancelled, let current = authStore.session,
                      current.user.id == session.user.id else { return }
                // Keep optional notification work off the homepage's critical path.
                async let notifications: Void = pushNotifications.configure(
                    configuration: configuration, session: current,
                    requestExecutor: authStore.requestExecutor(for: current.user.id)
                )
                await appDataStore?.loadHome(forceRefresh: needsHomeRecovery)
                await notifications
                if needsHomeRecovery {
                    // One delayed retry also handles brief service failures where
                    // the network path itself never changed. No polling loop.
                    do { try await Task.sleep(for: .seconds(6)) } catch { return }
                    guard !Task.isCancelled, authStore.session?.user.id == session.user.id else { return }
                    if needsHomeRecovery { await appDataStore?.loadHome(forceRefresh: true) }
                }
            }
            await refreshTimer
        }
        .onOpenURL { url in
            pushNotifications.handleDeepLink(url)
        }
    }

    private var lifecycleIdentity: String {
        "\(authStore.session?.user.id.uuidString ?? "signed-out")-\(authStore.isRestoringSession)-\(scenePhase == .active)-\(String(describing: connectivity.isConnected))"
    }

    private var needsHomeRecovery: Bool {
        appDataStore?.errorMessage != nil
            || appDataStore?.rankingsErrorMessage != nil
            || appDataStore?.sessionsErrorMessage != nil
            || appDataStore?.missionsErrorMessage != nil
    }

    private var appLoadIdentity: AppLoadIdentity {
        AppLoadIdentity(
            userID: authStore.session?.user.id,
            isRestoringSession: authStore.isRestoringSession
        )
    }

    private var isSessionDetailPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-session-detail-preview")
        #else
        false
        #endif
    }

    private var isScoreEntryPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-score-entry-preview")
        #else
        false
        #endif
    }

    private var isPlayerProfilePreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-player-profile-preview")
        #else
        false
        #endif
    }

    private var isRecentResultsPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-recent-results-preview")
        #else
        false
        #endif
    }

    private var isDoublesTeamProfilePreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-doubles-team-profile-preview")
        #else
        false
        #endif
    }

    private var isStartSessionPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-start-session-preview")
        #else
        false
        #endif
    }

    private var isRulesPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-rules-preview")
        #else
        false
        #endif
    }

    private var isSettingsPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-settings-preview")
        #else
        false
        #endif
    }

    private var isTopThreePreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-top-three-preview")
        #else
        false
        #endif
    }

    private var isChartScrubPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-chart-scrub-preview")
        #else
        false
        #endif
    }

    private var isRankingsPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-rankings-preview")
        #else
        false
        #endif
    }
}

#if !DEBUG
private struct RankingsPreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}

private struct SessionDetailPreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}

private struct ScoreEntryPreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}

private struct PlayerProfilePreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}

private struct RecentResultsPreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}

private struct DoublesTeamProfilePreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}

private struct StartSessionPreviewScreen: View {
    var body: some View {
        EmptyView()
    }
}
#endif

private enum MainTabSelection: Hashable {
    case home
    case sessions
    case rankings
    case more
}

private struct MainTabView: View {
    let dataStore: AppDataStore
    let authStore: AuthStore
    let pushNotifications: PushNotificationManager
    @State private var selectedTab = MainTabSelection.home
    @State private var requestedActiveSessionID: UUID?
    @State private var isActiveSessionDetailPresented = false

    private var requestedSessionID: UUID? {
        requestedActiveSessionID ?? pushNotifications.pendingSessionID
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(
                "Početna",
                systemImage: "house.fill",
                value: MainTabSelection.home
            ) {
                ActiveSessionAccessoryHost(
                    session: dataStore.activeSession,
                    isHidden: false,
                    openSession: openActiveSession
                ) {
                    HomeView(dataStore: dataStore)
                        .environment(
                            \.isActiveAppTab,
                            selectedTab == .home
                        )
                }
            }

            Tab(
                "Termini",
                systemImage: "figure.table.tennis",
                value: MainTabSelection.sessions
            ) {
                ActiveSessionAccessoryHost(
                    session: dataStore.activeSession,
                    isHidden: isActiveSessionDetailPresented,
                    openSession: openActiveSession
                ) {
                    SessionsView(
                        dataStore: dataStore,
                        requestedSessionID: requestedSessionID,
                        activeSessionDetailIsPresented:
                            $isActiveSessionDetailPresented,
                        didOpenRequestedSession: didOpenRequestedSession
                    )
                    .environment(
                        \.isActiveAppTab,
                        selectedTab == .sessions
                    )
                }
            }

            Tab(
                "Statistika",
                systemImage: "trophy.fill",
                value: MainTabSelection.rankings
            ) {
                ActiveSessionAccessoryHost(
                    session: dataStore.activeSession,
                    isHidden: false,
                    openSession: openActiveSession
                ) {
                    RankingsView(dataStore: dataStore)
                        .environment(
                            \.isActiveAppTab,
                            selectedTab == .rankings
                        )
                }
            }

            Tab(
                "Više",
                systemImage: "ellipsis",
                value: MainTabSelection.more
            ) {
                ActiveSessionAccessoryHost(
                    session: dataStore.activeSession,
                    isHidden: false,
                    openSession: openActiveSession
                ) {
                    AccountView(
                        email: authStore.session?.user.email,
                        player: authStore.session.flatMap { session in
                            dataStore.singlesRankings.first {
                                $0.id == session.user.id
                            }
                        },
                        dataStore: dataStore,
                        pushNotifications: pushNotifications,
                        authStore: authStore,
                        signOut: authStore.signOut
                    )
                }
            }
        }
        .tint(GweiloTheme.accent)
        .onChange(
            of: pushNotifications.pendingSessionID,
            initial: true
        ) {
            guard pushNotifications.pendingSessionID != nil else { return }
            selectedTab = .sessions
        }
        .onChange(
            of: pushNotifications.shouldOpenSessions,
            initial: true
        ) {
            guard pushNotifications.shouldOpenSessions else { return }
            selectedTab = .sessions
            pushNotifications.consumeSessionsDestination()
        }
        .onChange(
            of: pushNotifications.shouldOpenStatistics,
            initial: true
        ) {
            guard pushNotifications.shouldOpenStatistics else { return }
            selectedTab = .rankings
            pushNotifications.consumeStatisticsDestination()
        }
    }

    private func openActiveSession(_ session: SessionSummary) {
        requestedActiveSessionID = session.id
        selectedTab = .sessions
    }

    private func didOpenRequestedSession(_ sessionID: UUID) {
        if requestedActiveSessionID == sessionID {
            requestedActiveSessionID = nil
        }
        if pushNotifications.pendingSessionID == sessionID {
            pushNotifications.consumePendingSession(sessionID)
        }
    }
}

private struct ActiveSessionAccessoryHost<Content: View>: View {
    let session: SessionSummary?
    let isHidden: Bool
    let openSession: (SessionSummary) -> Void
    @ViewBuilder let content: Content

    var body: some View {
        content
            .floatingTabBarAccessory(
                isPresented: session != nil && !isHidden
            ) {
                if let session {
                    ActiveSessionFloatingButton(
                        session: session,
                        action: { openSession(session) }
                    )
                }
            }
    }
}

private struct ActiveSessionFloatingButton: View {
    let session: SessionSummary
    let action: () -> Void

    private var currentRound: Int {
        session.currentRound ?? 1
    }

    var body: some View {
        Button(action: action) {
            Text(
                "Termin u toku · Runda \(currentRound) od \(session.totalRounds)"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(GweiloTheme.background)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .contentShape(.capsule)
        }
        .buttonStyle(ResponsiveButtonStyle())
        .adaptiveSurface(
            in: Capsule(),
            interactive: true,
            tint: GweiloTheme.lime.opacity(0.50)
        )
        .accessibilityLabel(
            "Aktivan termin, runda \(currentRound) od \(session.totalRounds)"
        )
        .accessibilityHint("Otvara aktivni termin")
    }
}

private enum AccountDestination: Hashable {
    case profile
    case account
    case calculator
    case rules
    case users
    case activity
    case missions
    case settings
}

private struct AccountView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let email: String?
    let player: RankingEntry?
    let dataStore: AppDataStore
    let pushNotifications: PushNotificationManager
    let authStore: AuthStore
    let signOut: () -> Void
    @State private var showsSignOutConfirmation = false
    @State private var selectedDestination: AccountDestination?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    private var version: String {
        Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "—"
    }

    private var canAccessAdministration: Bool {
        dataStore.isAdmin
            && authStore.configuration != nil
            && authStore.session != nil
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            menu
                .navigationTitle("Više")
                .navigationSplitViewColumnWidth(GweiloTheme.sidebarWidth)
        } detail: {
            NavigationStack {
                destination
            }
            // A new menu selection starts at that section's root. Resizing keeps
            // the same selection and stack, including any in-progress form state.
            .id(selectedDestination)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: horizontalSizeClass, initial: true) {
            if horizontalSizeClass == .regular, selectedDestination == nil {
                selectedDestination = .settings
            }
        }
        .confirmationDialog(
            "Odjaviti se iz Gweilo aplikacije?",
            isPresented: $showsSignOutConfirmation,
            titleVisibility: .visible
        ) {
            Button("Odjavi se", role: .destructive) {
                Task {
                    await pushNotifications.unregisterCurrentDevice()
                    signOut()
                }
            }
            Button("Otkaži", role: .cancel) {}
        }
    }

    private var menu: some View {
        List(selection: $selectedDestination) {
            Section("NALOG") {
                LabeledContent("Prijavljen kao") {
                    Text(email ?? "Gweilo član")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if player != nil {
                    NavigationLink(value: AccountDestination.profile) {
                        Label("Moj profil igrača", systemImage: "person.text.rectangle")
                    }
                }

                NavigationLink(value: AccountDestination.account) {
                    Label("Podešavanja naloga", systemImage: "person.crop.circle")
                }
            }

            Section("KLUB") {
                NavigationLink(value: AccountDestination.calculator) {
                    Label("Elo kalkulator", systemImage: "plus.forwardslash.minus")
                }

                NavigationLink(value: AccountDestination.rules) {
                    Label("Pravila", systemImage: "book.closed")
                }
            }

            if canAccessAdministration {
                Section("ADMINISTRACIJA") {
                    NavigationLink(value: AccountDestination.users) {
                        Label(
                            "Upravljanje korisnicima",
                            systemImage: "person.2.badge.gearshape"
                        )
                    }

                    NavigationLink(value: AccountDestination.activity) {
                        Label(
                            "Aktivnost",
                            systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90"
                        )
                    }

                    NavigationLink(value: AccountDestination.missions) {
                        Label("Misije", systemImage: "scope")
                    }
                }
            }

            Section("APLIKACIJA") {
                NavigationLink(value: AccountDestination.settings) {
                    Label("Podešavanja", systemImage: "gearshape")
                }
                LabeledContent("Verzija", value: version)
                LabeledContent("Server", value: "www.gweilo.lol")
            }

            Section {
                Button("Odjavi se", role: .destructive) {
                    showsSignOutConfirmation = true
                }
            } footer: {
                Text("Podaci za prijavu bezbedno su sačuvani na ovom iPhone-u.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(GweiloTheme.background.ignoresSafeArea())
    }

    @ViewBuilder
    private var destination: some View {
        switch selectedDestination {
        case .profile:
            if let player {
                PlayerProfileView(player: player, dataStore: dataStore)
            } else {
                ContentUnavailableView("Profil nije dostupan", systemImage: "person.crop.circle")
            }
        case .account:
            AccountSettingsView(
                authStore: authStore,
                initialProfile: player.map {
                    AccountProfile(displayName: $0.name, avatarURL: $0.avatarURL)
                },
                refreshAppData: {
                    await dataStore.load(forceRefresh: true)
                }
            )
        case .calculator:
            EloCalculatorView(dataStore: dataStore)
        case .rules:
            RulesView(eligibility: dataStore.rankingEligibility)
        case .users, .activity, .missions:
            if dataStore.isAdmin,
               let configuration = authStore.configuration,
               let session = authStore.session {
                switch selectedDestination {
                case .users:
                    AdminUsersView(
                        configuration: configuration,
                        accessToken: session.accessToken,
                        currentUserID: session.user.id
                    )
                case .activity:
                    AdminActivityView(
                        configuration: configuration,
                        accessToken: session.accessToken,
                        currentUserID: session.user.id
                    )
                default:
                    AdminMissionsView(
                        configuration: configuration,
                        accessToken: session.accessToken
                    )
                }
            } else {
                ContentUnavailableView("Administracija nije dostupna", systemImage: "lock")
            }
        case .settings, nil:
            SettingsView(pushNotifications: pushNotifications)
        }
    }
}

private struct SettingsView: View {
    let pushNotifications: PushNotificationManager
    @AppStorage(GweiloPreferenceKey.hapticsEnabled)
    private var hapticsEnabled = true
    @AppStorage(GweiloPreferenceKey.confirmRoundSubmission)
    private var confirmsRoundSubmission = false

    init(
        pushNotifications: PushNotificationManager = .shared
    ) {
        self.pushNotifications = pushNotifications
    }

    var body: some View {
        ZStack {
            ArenaBackground()

            List {
                Section {
                    Toggle(isOn: $hapticsEnabled) {
                        Label("Vibracija pri unosu rezultata", systemImage: "waveform")
                    }
                    .tint(GweiloTheme.lime)

                    Toggle(isOn: $confirmsRoundSubmission) {
                        Label("Potvrda čuvanja runde", systemImage: "checkmark.shield")
                    }
                    .tint(GweiloTheme.lime)
                } header: {
                    Text("IGRA")
                } footer: {
                    Text(
                        "Potvrda je preporučena. Server dodatno štiti svaku rundu od dvostrukog čuvanja."
                    )
                }

                NotificationSettingsSection(
                    manager: pushNotifications
                )

                Section {
                    LabeledContent("Izgled", value: "Tamni")
                    LabeledContent("Elo obračun", value: "Server")
                    LabeledContent("Izvor podataka", value: "Supabase")
                } header: {
                    Text("SISTEM")
                } footer: {
                    Text(
                        "Izgled i način obračuna rejtinga unapred su određeni i ovde su prikazani radi jasnoće."
                    )
                }
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Podešavanja")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LeaderboardRule: Identifiable {
    let id: String
    let marker: String
    let title: String
    let description: String
    let accent: Color
}

private struct RulesView: View {
    let eligibility: RankingEligibility

    init(eligibility: RankingEligibility = .fallback) {
        self.eligibility = eligibility
    }

    private var rules: [LeaderboardRule] {
        [
        LeaderboardRule(
            id: "singles",
            marker:
                "\(eligibility.singles.minimumMatches) / "
                + "\(eligibility.singles.maximumInactivityDays)",
            title: "Lista singl igrača",
            description:
                "Odigrati najmanje \(eligibility.singles.minimumMatches) singl mečeva "
                + "i najmanje jedan singl meč u poslednjih "
                + "\(eligibility.singles.maximumInactivityDays) dana.",
            accent: GweiloTheme.lime
        ),
        LeaderboardRule(
            id: "doubles-players",
            marker:
                "\(eligibility.doublesPlayers.minimumMatches) / "
                + "\(eligibility.doublesPlayers.maximumInactivityDays)",
            title: "Igrači dublova",
            description:
                "Odigrati najmanje \(eligibility.doublesPlayers.minimumMatches) dubl mečeva "
                + "i najmanje jedan dubl meč u poslednjih "
                + "\(eligibility.doublesPlayers.maximumInactivityDays) dana.",
            accent: GweiloTheme.accentBright
        ),
        LeaderboardRule(
            id: "doubles-teams",
            marker:
                "\(eligibility.doublesTeams.minimumMatches) / "
                + "\(eligibility.doublesTeams.maximumInactivityDays)",
            title: "Dubl timovi",
            description:
                "Tim mora zajedno odigrati najmanje \(eligibility.doublesTeams.minimumMatches) mečeva "
                + "i bar jedan zajednički meč u poslednjih "
                + "\(eligibility.doublesTeams.maximumInactivityDays) dana.",
            accent: GweiloTheme.cyan
        ),
        LeaderboardRule(
            id: "return",
            marker: "AUTO",
            title: "Povratak na listu",
            description:
                "Rezultati i Elo se nikada ne brišu. Igrač ili tim automatski se vraća čim ponovo ispuni uslove.",
            accent: GweiloTheme.coral
        )
        ]
    }

    var body: some View {
        ZStack {
            ArenaBackground()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    RulesHero()

                    ForEach(rules) { rule in
                        LeaderboardRuleRow(rule: rule)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Pravila")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RulesHero: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text("GWEILO")
                    .foregroundStyle(GweiloTheme.background)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(GweiloTheme.lime)

                Text("USLOVI ZA LISTU")
                    .foregroundStyle(GweiloTheme.lime)
                    .tracking(1.5)
            }
            .font(.caption2.weight(.black))

            Text("Zasluži svoje mesto.\nOstani aktivan.")
                .font(
                    GweiloTheme.displayFont(
                        size: 42,
                        relativeTo: .largeTitle
                    )
                )
                .textCase(.uppercase)
                .tracking(0.2)

            Text(
                "Ova pravila određuju ko se prikazuje u Statistici i među najbolja 3. Igrač ili tim koji ne ispunjava uslove samo se sakriva — rezultati i Elo ostaju sačuvani."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 28)
        .padding(.bottom, 30)
    }
}

private struct LeaderboardRuleRow: View {
    let rule: LeaderboardRule

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            Text(rule.marker)
                .font(.caption.monospacedDigit().weight(.black))
                .foregroundStyle(rule.accent)
                .frame(width: 54, alignment: .leading)

            VStack(alignment: .leading, spacing: 7) {
                Text(rule.title)
                    .font(.headline)

                Text(rule.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 20)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(GweiloTheme.hairline)
                .frame(height: 0.7)
        }
        .accessibilityElement(children: .combine)
    }
}
