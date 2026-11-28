import XCTest
import SwiftUI
@testable import Gweilo

final class SessionDetailModelTests: XCTestCase {
    @MainActor
    func testSessionEloIncludesNewPlayersAt1500FromTheirFirstMatch() throws {
        let players = ["New player", "Opponent"].map {
            SessionCreationPlayer(id: UUID(), name: $0, avatarURL: nil, elo: nil)
        }
        let ratings = SessionPlayerRatingSnapshot.makeLookup(players: players, ratings: [])

        for player in players {
            let projection = try XCTUnwrap(SessionPlayerEloProjection.make(
                for: player, selectedPlayers: players, ratingsByPlayerID: ratings
            ))
            XCTAssertEqual(projection.currentElo, 1500)
            XCTAssertEqual(projection.minimumChange, -20)
            XCTAssertEqual(projection.maximumChange, 20)
            XCTAssertTrue(projection.hasOpponents)
            XCTAssertEqual(ratings[player.id]?.matchesPlayed, 0)
        }
    }

    @MainActor
    func testSessionEloUsesActualRatingsAndMatchCountsWithoutLeaderboardEligibility() throws {
        let players = ["Below 15 matches", "Inactive player"].map {
            SessionCreationPlayer(id: UUID(), name: $0, avatarURL: nil, elo: nil)
        }
        let ratingPlayers = zip(players, [12, 80]).map { player, matches in
            EloCalculatorPlayer(
                id: player.id, name: player.name, avatarURL: nil,
                elo: 1625.75, matchesPlayed: matches
            )
        }
        let ratings = SessionPlayerRatingSnapshot.makeLookup(players: players, ratings: ratingPlayers)

        for (player, expectedDelta) in zip(players, [16, 12]) {
            let projection = try XCTUnwrap(SessionPlayerEloProjection.make(
                for: player, selectedPlayers: players, ratingsByPlayerID: ratings
            ))
            XCTAssertEqual(ratings[player.id]?.elo, 1625.75)
            XCTAssertEqual(projection.currentElo, 1626)
            XCTAssertEqual(projection.minimumChange, -expectedDelta)
            XCTAssertEqual(projection.maximumChange, expectedDelta)
        }
    }

    @MainActor
    func testSessionEloKeepsPlaceholderGuestsUnrated() throws {
        let player = SessionCreationPlayer(id: UUID(), name: "New player", avatarURL: nil, elo: nil)
        let guest = SessionCreationPlayer(
            id: UUID(), name: "Guest", avatarURL: nil, elo: nil, isPlaceholder: true
        )
        let players = [player, guest]
        let ratings = SessionPlayerRatingSnapshot.makeLookup(players: players, ratings: [])
        let projection = try XCTUnwrap(SessionPlayerEloProjection.make(
            for: player, selectedPlayers: players, ratingsByPlayerID: ratings
        ))

        XCTAssertEqual(projection.currentElo, 1500)
        XCTAssertFalse(projection.hasOpponents)
        XCTAssertEqual(projection.minimumChange, 0)
        XCTAssertEqual(projection.maximumChange, 0)
        XCTAssertNil(ratings[guest.id])
        XCTAssertNil(SessionPlayerEloProjection.make(
            for: guest, selectedPlayers: players, ratingsByPlayerID: ratings
        ))
    }

    @MainActor
    func testHomeChartTransitionIdentityTracksShapeAndColorButNotRefetches() {
        let original = [HomeEloTrendPoint(elo: 1500, delta: nil), HomeEloTrendPoint(elo: 1510, delta: 10)]
        let identicalRefetch = original.map { HomeEloTrendPoint(elo: $0.elo, delta: $0.delta) }
        let newShape = [original[0], HomeEloTrendPoint(elo: 1505, delta: 10)]
        let newColor = [original[0], HomeEloTrendPoint(elo: 1510, delta: -10)]
        XCTAssertEqual(Set([original, identicalRefetch]).count, 1)
        XCTAssertEqual(Set([original, newShape, newColor]).count, 3)
    }

    @MainActor
    func testOpportunityAdjustedFormUsesThirtyPercentBoundary() {
        XCTAssertEqual(EloPerformanceBand(formScore: 0.3), .gain)
        XCTAssertEqual(EloPerformanceBand(formScore: 0.299), .steady)
        XCTAssertEqual(EloPerformanceBand(formScore: -0.299), .steady)
        XCTAssertEqual(EloPerformanceBand(formScore: -0.3), .loss)
    }

    @MainActor
    func testRankingEntryFallsBackWhenFormScoresAreUnavailable() {
        let entry = RankingEntry(
            id: UUID(),
            name: "Ivan",
            avatarURL: nil,
            elo: 1_800,
            matches: 100,
            wins: 70,
            losses: 25,
            draws: 5,
            rankDays: nil,
            recentForm: [4, 0, -4]
        )

        XCTAssertEqual(entry.resolvedRecentFormScores, [0.8, 0, -0.8])
    }

    @MainActor
    func testHomeEloTrendReconstructsImmediateHistoryFromRecentForm() {
        let player = makeHomeTrendPlayer(
            elo: 1_500,
            recentForm: [8, -4, 11]
        )

        let trend = HomeEloTrend.make(player: player, history: nil)

        XCTAssertEqual(trend.matchCount, 3)
        XCTAssertNil(trend.sessionCount)
        XCTAssertEqual(trend.delta, 15)
        XCTAssertEqual(trend.points.map(\.elo), [1_485, 1_493, 1_489, 1_500])
        XCTAssertEqual(trend.points.compactMap(\.delta), [8, -4, 11])
    }

    @MainActor
    func testHomeEloTrendUsesEveryMatchFromLatestEightSessions() {
        let player = makeHomeTrendPlayer(elo: 1_500, recentForm: [99])
        let sessionIDs = (0..<10).map { _ in UUID() }
        let startDate = Date(timeIntervalSince1970: 1_700_000_000)
        let historyPoints = (1...30).map { match in
            let sessionIndex = (match - 1) / 3
            return PlayerEloHistoryPoint(
                match: match,
                elo: Double(1_400 + (match * 5)),
                date: startDate.addingTimeInterval(Double(sessionIndex)),
                sessionID: sessionIDs[sessionIndex],
                opponent: "Igrač \(match)",
                delta: 5
            )
        }
        let history = PlayerEloHistory(
            points: historyPoints,
            currentElo: 1_550
        )

        let trend = HomeEloTrend.make(player: player, history: history)

        XCTAssertEqual(trend.sessionCount, 8)
        XCTAssertEqual(trend.matchCount, 24)
        XCTAssertEqual(trend.points.count, 25)
        XCTAssertEqual(trend.points.first?.elo, 1_430)
        XCTAssertEqual(trend.points.last?.elo, 1_550)
        XCTAssertEqual(trend.delta, 120)
        XCTAssertEqual(trend.rangeLabel, "POSLEDNJIH 8 TERMINA · 24 MEČA")
    }

    @MainActor
    func testHomeEloTrendGroupsLegacyHistoryBySharedSessionDate() {
        let player = makeHomeTrendPlayer(elo: 1_500, recentForm: [99])
        let startDate = Date(timeIntervalSince1970: 1_700_000_000)
        let historyPoints = (1...20).map { match in
            let sessionIndex = (match - 1) / 2
            return PlayerEloHistoryPoint(
                match: match,
                elo: Double(1_400 + match),
                date: startDate.addingTimeInterval(Double(sessionIndex)),
                opponent: "Igrač \(match)",
                delta: 1
            )
        }
        let history = PlayerEloHistory(
            points: historyPoints,
            currentElo: 1_420
        )

        let trend = HomeEloTrend.make(player: player, history: history)

        XCTAssertEqual(trend.sessionCount, 8)
        XCTAssertEqual(trend.matchCount, 16)
        XCTAssertEqual(trend.points.first?.elo, 1_404)
        XCTAssertEqual(trend.points.last?.elo, 1_420)
    }

    @MainActor
    func testHomeEloTrendHandlesPlayerWithoutHistory() {
        let player = makeHomeTrendPlayer(elo: 1_500, recentForm: [])

        let trend = HomeEloTrend.make(player: player, history: nil)

        XCTAssertEqual(trend.matchCount, 0)
        XCTAssertNil(trend.sessionCount)
        XCTAssertEqual(
            trend.points,
            [HomeEloTrendPoint(elo: 1_500, delta: nil)]
        )
        XCTAssertNil(trend.delta)
    }

    @MainActor
    func testLatestSessionPerformanceOverridesStaleCachedStatistics() {
        let oldSessionID = UUID()
        let latestSessionID = UUID()
        let history = PlayerEloHistory(
            points: [
                PlayerEloHistoryPoint(
                    match: 1,
                    elo: 1_490,
                    date: Date(timeIntervalSince1970: 1_000),
                    sessionID: oldSessionID,
                    opponent: "Leo",
                    delta: -10
                ),
                PlayerEloHistoryPoint(
                    match: 2,
                    elo: 1_496,
                    date: Date(timeIntervalSince1970: 2_000),
                    sessionID: latestSessionID,
                    opponent: "Andrej",
                    delta: 6
                ),
                PlayerEloHistoryPoint(
                    match: 3,
                    elo: 1_509,
                    date: Date(timeIntervalSince1970: 2_000),
                    sessionID: latestSessionID,
                    opponent: "Mile",
                    delta: 13
                )
            ],
            currentElo: 1_509
        )

        let performance = HomeLatestSessionPerformance.resolve(
            cachedDelta: -10,
            cachedFormScore: -0.7,
            history: history
        )

        XCTAssertEqual(performance.delta, 19)
        XCTAssertEqual(performance.formScore, -0.7)
    }

    @MainActor
    func testLatestSessionPerformanceKeepsNeutralMoodWhenDeltaIsNegative() {
        let history = PlayerEloHistory(
            points: [
                PlayerEloHistoryPoint(
                    match: 1,
                    elo: 1_496,
                    date: Date(timeIntervalSince1970: 2_000),
                    sessionID: UUID(),
                    opponent: "Leo",
                    delta: -4
                )
            ],
            currentElo: 1_496
        )

        let performance = HomeLatestSessionPerformance.resolve(
            cachedDelta: -4,
            cachedFormScore: -0.15,
            history: history
        )

        XCTAssertEqual(performance.delta, -4)
        XCTAssertEqual(EloPerformanceBand(formScore: performance.formScore), .steady)
    }

    @MainActor
    func testLatestSessionPerformanceKeepsCacheWithoutHistory() {
        let performance = HomeLatestSessionPerformance.resolve(
            cachedDelta: -10,
            cachedFormScore: -0.7,
            history: nil
        )

        XCTAssertEqual(performance.delta, -10)
        XCTAssertEqual(performance.formScore, -0.7)
    }

    @MainActor
    func testRoundReceiptImmediatelyAdvancesAndAppliesFutureMatchups() {
        let playerIDs = (1...4).map { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", $0))! }
        let firstMatchID = UUID()
        let nextMatchID = UUID()
        let participants = playerIDs.enumerated().map { index, id in
            SessionParticipant(id: id, name: "Player \(index + 1)", avatarURL: nil, team: nil)
        }
        let original = SessionDetail(
            session: SessionSummary(
                id: UUID(), createdAt: .now, playerCount: 4, status: .active,
                currentRound: 1, totalRounds: 2, singlesMatches: 0, doublesMatches: 0,
                bestPlayer: nil, bestDelta: nil, worstPlayer: nil, worstDelta: nil
            ),
            participants: participants,
            singlesPerformance: [], doublesPlayerPerformance: [], doublesTeamPerformance: [],
            rounds: [
                SessionRound(number: 1, matches: [
                    SessionMatch(
                        id: firstMatchID, roundNumber: 1, type: .singles, order: 0,
                        playerIDs: Array(playerIDs.prefix(2)), isCompleted: false,
                        teamOneScore: nil, teamTwoScore: nil
                    )
                ], restingPlayers: Array(participants.suffix(2))),
                SessionRound(number: 2, matches: [
                    SessionMatch(
                        id: nextMatchID, roundNumber: 2, type: .singles, order: 0,
                        playerIDs: Array(playerIDs.prefix(2)), isCompleted: false,
                        teamOneScore: nil, teamTwoScore: nil
                    )
                ], restingPlayers: Array(participants.suffix(2)))
            ]
        )
        let receipt = RoundSubmissionResult(
            success: true, message: nil, ratingsDeferred: nil, ratingsApplied: true,
            combinedWithRound: nil, completedRound: 1, nextRound: 2,
            sessionStatus: .active,
            futureMatches: [RoundSubmissionResult.FutureRoundMatchUpdate(
                matchID: nextMatchID, roundNumber: 2,
                playerIDs: Array(playerIDs.suffix(2)), isRated: true
            )]
        )

        let updated = original.applying(
            receipt,
            scores: [RoundMatchScoreSubmission(matchId: firstMatchID, team1Score: 3, team2Score: 1)],
            roundNumber: 1
        )

        XCTAssertEqual(updated.session.currentRound, 2)
        XCTAssertTrue(updated.rounds[0].matches[0].isCompleted)
        XCTAssertEqual(updated.rounds[0].matches[0].teamOneScore, 3)
        XCTAssertEqual(updated.rounds[1].matches[0].playerIDs, Array(playerIDs.suffix(2)))
        XCTAssertEqual(updated.rounds[1].restingPlayers.map(\.id), Array(playerIDs.prefix(2)))
    }

    @MainActor
    private func makeHomeTrendPlayer(
        elo: Int,
        recentForm: [Double]
    ) -> RankingEntry {
        RankingEntry(
            id: UUID(),
            name: "Ivan",
            avatarURL: nil,
            elo: elo,
            matches: recentForm.count,
            wins: 0,
            losses: 0,
            draws: 0,
            rankDays: nil,
            recentForm: recentForm
        )
    }

    private let ivanID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let garaID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let leoID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
    private let miladinID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!

    @MainActor
    func testRoundSelectionStartsOnCurrentRound() {
        let selection = SessionRoundSelectionResolver.resolve(
            previousSelection: nil,
            previousCurrentRound: nil,
            loadedCurrentRound: 2,
            availableRounds: [1, 2, 3]
        )

        XCTAssertEqual(selection, 2)
    }

    @MainActor
    func testRoundSelectionAdvancesWhenViewedRoundWasCurrent() {
        let selection = SessionRoundSelectionResolver.resolve(
            previousSelection: 2,
            previousCurrentRound: 2,
            loadedCurrentRound: 3,
            availableRounds: [1, 2, 3]
        )

        XCTAssertEqual(selection, 3)
    }

    @MainActor
    func testRoundSelectionPreservesBrowsedRoundAcrossRefresh() {
        let selection = SessionRoundSelectionResolver.resolve(
            previousSelection: 1,
            previousCurrentRound: 2,
            loadedCurrentRound: 3,
            availableRounds: [1, 2, 3]
        )

        XCTAssertEqual(selection, 1)
    }

    @MainActor
    func testRoundSelectionFallsBackWhenBrowsedRoundDisappears() {
        let selection = SessionRoundSelectionResolver.resolve(
            previousSelection: 4,
            previousCurrentRound: 3,
            loadedCurrentRound: 2,
            availableRounds: [1, 2, 3]
        )

        XCTAssertEqual(selection, 2)
    }

    @MainActor
    func testSinglesNamesFollowStoredPlayerOrder() {
        let detail = makeDetail()

        let names = detail.teamNames(for: [garaID, ivanID])

        XCTAssertEqual(names.0, "Gara")
        XCTAssertEqual(names.1, "Ivan")
    }

    @MainActor
    func testDoublesNamesPreserveStoredTeamPairings() {
        let detail = makeDetail()

        let names = detail.teamNames(
            for: [ivanID, garaID, leoID, miladinID]
        )

        XCTAssertEqual(names.0, "Ivan + Gara")
        XCTAssertEqual(names.1, "Leo + Miladin")
    }

    @MainActor
    func testHalfSessionResultsCollapsePairsAndAlignReversedPlayers() throws {
        let fixture = makeHalfSessionRounds()

        let matches = try XCTUnwrap(
            SessionHalfResultGrouper.groupedMatches(
                playerCount: 4,
                rounds: fixture.rounds
            )
        )

        XCTAssertEqual(matches.count, 6)
        XCTAssertEqual(Set(matches.map(\.id)), Set(fixture.secondHalfIDs))

        let reversedMatch = try XCTUnwrap(
            matches.first { $0.id == fixture.secondHalfIDs[0] }
        )
        XCTAssertEqual(reversedMatch.playerIDs, [garaID, ivanID])
        XCTAssertEqual(reversedMatch.teamOneScore, 3)
        XCTAssertEqual(reversedMatch.teamTwoScore, 6)
    }

    @MainActor
    func testHalfSessionEditUsesStoredSecondHalfAndAlignedFirstHalf() throws {
        let fixture = makeHalfSessionRounds()
        let detail = makeDetail(rounds: fixture.rounds)
        let displayedMatches = try XCTUnwrap(
            SessionHalfResultGrouper.groupedMatches(
                playerCount: 4,
                rounds: fixture.rounds
            )
        )
        let displayedMatch = try XCTUnwrap(
            displayedMatches.first { $0.id == fixture.secondHalfIDs[0] }
        )

        let context = try XCTUnwrap(
            SessionMatchEditContext(
                displayedMatch: displayedMatch,
                detail: detail
            )
        )
        let firstHalf = try XCTUnwrap(context.parts.first { $0.half == 1 })
        let combined = try XCTUnwrap(context.combinedScore(
            editing: context.match.id,
            teamOneScore: 4,
            teamTwoScore: 2
        ))

        XCTAssertEqual(context.match.id, fixture.secondHalfIDs[0])
        XCTAssertEqual(context.match.playerIDs, [garaID, ivanID])
        XCTAssertEqual(context.match.teamOneScore, 2)
        XCTAssertEqual(context.match.teamTwoScore, 3)
        XCTAssertEqual(firstHalf.match.roundNumber, 1)
        XCTAssertEqual(firstHalf.teamOneScore, 1)
        XCTAssertEqual(firstHalf.teamTwoScore, 3)
        XCTAssertEqual(combined.teamOne, 5)
        XCTAssertEqual(combined.teamTwo, 5)
    }

    @MainActor
    func testHalfSessionEditorCanSaveFirstHalfWithReversedStoredPlayers() throws {
        let fixture = makeHalfSessionRounds()
        let second = fixture.rounds[3].matches[0]
        let context = try XCTUnwrap(SessionMatchEditContext(
            displayedMatch: second, detail: makeDetail(rounds: fixture.rounds)
        ))
        let first = try XCTUnwrap(context.parts.first { $0.half == 1 })
        let total = try XCTUnwrap(context.combinedScore(editing: first.id, teamOneScore: 0, teamTwoScore: 4))
        let stored = first.storedScore(teamOne: 0, teamTwo: 4)

        XCTAssertEqual(context.parts.count, 2)
        XCTAssertEqual(context.teamOneName, "Gara")
        XCTAssertEqual(context.teamTwoName, "Ivan")
        XCTAssertEqual(first.id, fixture.firstHalfIDs[0])
        XCTAssertEqual(total.teamOne, 2)
        XCTAssertEqual(total.teamTwo, 7)
        XCTAssertEqual(stored.teamOne, 4)
        XCTAssertEqual(stored.teamTwo, 0)
    }

    @MainActor
    func testHalfSessionEditorCanStartOnFirstHalfAndSaveSecond() throws {
        let fixture = makeHalfSessionRounds()
        let first = fixture.rounds[0].matches[0]
        let context = try XCTUnwrap(SessionMatchEditContext(
            displayedMatch: first, detail: makeDetail(rounds: fixture.rounds)
        ))
        let second = try XCTUnwrap(context.parts.first { $0.half == 2 })
        let total = try XCTUnwrap(context.combinedScore(editing: second.id, teamOneScore: 5, teamTwoScore: 0))
        let stored = second.storedScore(teamOne: 5, teamTwo: 0)

        XCTAssertEqual(second.id, fixture.secondHalfIDs[0])
        XCTAssertEqual(second.teamOneScore, 3)
        XCTAssertEqual(second.teamTwoScore, 2)
        XCTAssertEqual(total.teamOne, 8)
        XCTAssertEqual(total.teamTwo, 1)
        XCTAssertEqual(stored.teamOne, 0)
        XCTAssertEqual(stored.teamTwo, 5)
    }

    @MainActor
    func testHalfSessionEditorAlignsSameOrderAndDoesNotInventMissingScores() throws {
        let fixture = makeHalfSessionRounds(firstSettlementCompleted: false)
        let context = try XCTUnwrap(SessionMatchEditContext(
            displayedMatch: fixture.rounds[0].matches[0], detail: makeDetail(rounds: fixture.rounds)
        ))
        XCTAssertFalse(context.parts[1].match.isCompleted)
        XCTAssertNil(context.combinedScore(editing: context.match.id, teamOneScore: 0, teamTwoScore: 0))

        let sameOrder = try XCTUnwrap(SessionMatchEditContext(
            displayedMatch: fixture.rounds[3].matches[1], detail: makeDetail(rounds: fixture.rounds)
        ))
        let first = sameOrder.parts[0]
        let total = try XCTUnwrap(sameOrder.combinedScore(editing: first.id, teamOneScore: 1, teamTwoScore: 2))
        XCTAssertFalse(first.reversed)
        XCTAssertEqual(first.storedScore(teamOne: 1, teamTwo: 2).teamOne, 1)
        XCTAssertEqual(total.teamOne, 3)
        XCTAssertEqual(total.teamTwo, 5)
    }

    @MainActor
    func testMatchEditorRequiresFullTwoHalfSchedule() throws {
        let fixture = makeHalfSessionRounds()
        let rounds = Array(fixture.rounds.prefix(1))
        let context = try XCTUnwrap(SessionMatchEditContext(
            displayedMatch: rounds[0].matches[0], detail: makeDetail(rounds: rounds)
        ))
        XCTAssertEqual(context.parts.count, 1)
        XCTAssertNil(context.parts[0].half)
        XCTAssertFalse(context.parts[0].reversed)
    }

    @MainActor
    func testHalfSessionResultsKeepUnsettledPairAsSeparateMatches() throws {
        let fixture = makeHalfSessionRounds(firstSettlementCompleted: false)

        let matches = try XCTUnwrap(
            SessionHalfResultGrouper.groupedMatches(
                playerCount: 4,
                rounds: fixture.rounds
            )
        )

        XCTAssertEqual(matches.count, 7)
        XCTAssertTrue(matches.contains { $0.id == fixture.firstHalfIDs[0] })
        XCTAssertTrue(matches.contains { $0.id == fixture.secondHalfIDs[0] })
    }

    @MainActor
    func testHalfSessionResultsRequireTheMirroredAllSinglesShape() {
        let fixture = makeHalfSessionRounds()
        var malformedRounds = fixture.rounds
        malformedRounds.removeLast()

        XCTAssertNil(
            SessionHalfResultGrouper.groupedMatches(
                playerCount: 4,
                rounds: malformedRounds
            )
        )
    }

    @MainActor
    func testSixPlayerSinglesResultsCollapseMirroredHalves() throws {
        let playerIDs = (1...6).map { index in
            UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!
        }
        let firstHalfPairs = [
            [[0, 1], [2, 3], [4, 5]],
            [[0, 3], [1, 5], [2, 4]],
            [[0, 5], [3, 4], [1, 2]],
            [[0, 4], [5, 2], [3, 1]],
            [[0, 2], [4, 1], [5, 3]]
        ]
        var secondHalfIDs: [UUID] = []
        let rounds = (1...10).map { roundNumber in
            let pairIndexes = firstHalfPairs[(roundNumber - 1) % 5]
            let matches = pairIndexes.enumerated().map { order, pair in
                let matchID = UUID()
                if roundNumber > 5 { secondHalfIDs.append(matchID) }
                return SessionMatch(
                    id: matchID,
                    roundNumber: roundNumber,
                    type: .singles,
                    order: order,
                    playerIDs: pair.map { playerIDs[$0] },
                    isCompleted: true,
                    teamOneScore: roundNumber <= 5 ? 2 : 1,
                    teamTwoScore: roundNumber <= 5 ? 4 : 2
                )
            }
            return SessionRound(
                number: roundNumber,
                matches: matches,
                restingPlayers: []
            )
        }

        let matches = try XCTUnwrap(
            SessionHalfResultGrouper.groupedMatches(
                playerCount: 6,
                rounds: rounds
            )
        )

        XCTAssertEqual(matches.count, 15)
        XCTAssertEqual(Set(matches.map(\.id)), Set(secondHalfIDs))
        XCTAssertTrue(
            matches.allSatisfy {
                $0.teamOneScore == 3 && $0.teamTwoScore == 6
            }
        )
    }

    @MainActor
    func testPlayerMatchFilterKeepsSelectedSinglesPlayerFirst() throws {
        let matchID = UUID()
        let match = SessionMatch(
            id: matchID,
            roundNumber: 2,
            type: .singles,
            order: 0,
            playerIDs: [ivanID, garaID],
            isCompleted: true,
            teamOneScore: 11,
            teamTwoScore: 7,
            eloPrediction: MatchEloPrediction(
                matchId: matchID,
                ratingType: "singles",
                team1: EloSidePrediction(
                    rating: 1_550,
                    win: 8,
                    draw: -4,
                    loss: -16
                ),
                team2: EloSidePrediction(
                    rating: 1_480,
                    win: 16,
                    draw: 4,
                    loss: -8
                )
            )
        )

        let filtered = SessionPlayerMatchFilter.matches(
            for: garaID,
            in: [match]
        )
        XCTAssertEqual(filtered.count, 1)
        let result = try XCTUnwrap(filtered.first)

        XCTAssertEqual(result.playerIDs, [garaID, ivanID])
        XCTAssertEqual(result.teamOneScore, 7)
        XCTAssertEqual(result.teamTwoScore, 11)
        XCTAssertEqual(result.eloPrediction?.team1.rating, 1_480)
        XCTAssertEqual(result.eloPrediction?.team2.rating, 1_550)
    }

    @MainActor
    func testPlayerMatchFilterMovesSelectedDoublesTeamAndPlayerFirst() throws {
        let match = SessionMatch(
            id: UUID(),
            roundNumber: 3,
            type: .doubles,
            order: 1,
            playerIDs: [ivanID, garaID, leoID, miladinID],
            isCompleted: true,
            teamOneScore: 2,
            teamTwoScore: 3
        )

        let filtered = SessionPlayerMatchFilter.matches(
            for: miladinID,
            in: [match]
        )
        XCTAssertEqual(filtered.count, 1)
        let result = try XCTUnwrap(filtered.first)

        XCTAssertEqual(
            result.playerIDs,
            [miladinID, leoID, ivanID, garaID]
        )
        XCTAssertEqual(result.teamOneScore, 3)
        XCTAssertEqual(result.teamTwoScore, 2)

        let profileResult = makeDetail().playerProfileResult(
            for: result,
            selectedPlayerID: miladinID,
            eloAfter: 1_542,
            eloDelta: 12
        )
        XCTAssertEqual(profileResult.opponent, "Ivan + Gara")
        XCTAssertEqual(profileResult.scoreFor, 3)
        XCTAssertEqual(profileResult.scoreAgainst, 2)
        XCTAssertEqual(profileResult.outcome, .win)
        XCTAssertEqual(profileResult.elo, 1_542)
        XCTAssertEqual(profileResult.delta, 12)
    }

    @MainActor
    func testPlayerMatchFilterLimitsResultsToSelectedMatchType() {
        let singles = SessionMatch(
            id: UUID(),
            roundNumber: 1,
            type: .singles,
            order: 0,
            playerIDs: [ivanID, garaID],
            isCompleted: true,
            teamOneScore: 11,
            teamTwoScore: 7
        )
        let doubles = SessionMatch(
            id: UUID(),
            roundNumber: 2,
            type: .doubles,
            order: 0,
            playerIDs: [ivanID, garaID, leoID, miladinID],
            isCompleted: true,
            teamOneScore: 3,
            teamTwoScore: 1
        )

        let filtered = SessionPlayerMatchFilter.matches(
            for: ivanID,
            type: .singles,
            in: [singles, doubles]
        )

        XCTAssertEqual(filtered.map(\.id), [singles.id])
    }

    @MainActor
    func testPlayerMatchFilterPreservesHalfSessionGrouping() throws {
        let fixture = makeHalfSessionRounds()
        let displayedMatches = SessionCompletedMatchPresenter.matches(
            playerCount: 4,
            rounds: fixture.rounds
        )

        let filtered = SessionPlayerMatchFilter.matches(
            for: ivanID,
            in: displayedMatches
        )

        XCTAssertEqual(displayedMatches.count, 6)
        XCTAssertEqual(filtered.count, 3)
        XCTAssertTrue(filtered.allSatisfy { $0.playerIDs.first == ivanID })
        XCTAssertTrue(
            filtered.allSatisfy {
                fixture.secondHalfIDs.contains($0.id)
            }
        )
    }

    @MainActor
    func testPlayerProfileResultsUseCommittedEloSnapshotsPerRatingType() throws {
        let singlesOneID = UUID()
        let doublesID = UUID()
        let singlesTwoID = UUID()
        let rounds = [
            SessionRound(
                number: 1,
                matches: [
                    SessionMatch(
                        id: singlesOneID,
                        roundNumber: 1,
                        type: .singles,
                        order: 0,
                        playerIDs: [ivanID, garaID],
                        isCompleted: true,
                        teamOneScore: 11,
                        teamTwoScore: 8
                    ),
                    SessionMatch(
                        id: doublesID,
                        roundNumber: 1,
                        type: .doubles,
                        order: 1,
                        playerIDs: [ivanID, garaID, leoID, miladinID],
                        isCompleted: true,
                        teamOneScore: 2,
                        teamTwoScore: 3
                    )
                ],
                restingPlayers: []
            ),
            SessionRound(
                number: 2,
                matches: [
                    SessionMatch(
                        id: singlesTwoID,
                        roundNumber: 2,
                        type: .singles,
                        order: 0,
                        playerIDs: [garaID, ivanID],
                        isCompleted: true,
                        teamOneScore: 11,
                        teamTwoScore: 7
                    )
                ],
                restingPlayers: []
            )
        ]
        let detail = makeDetail(
            singlesPerformance: [
                makePerformance(
                    playerID: ivanID,
                    eloBefore: 1_500,
                    eloAfter: 1_507
                )
            ],
            doublesPerformance: [
                makePerformance(
                    playerID: ivanID,
                    eloBefore: 1_600,
                    eloAfter: 1_592
                )
            ],
            rounds: rounds,
            snapshots: [
                SessionPlayerEloSnapshot(
                    matchID: singlesOneID,
                    playerID: ivanID,
                    elo: 1_512
                ),
                SessionPlayerEloSnapshot(
                    matchID: doublesID,
                    playerID: ivanID,
                    elo: 1_592
                ),
                SessionPlayerEloSnapshot(
                    matchID: singlesTwoID,
                    playerID: ivanID,
                    elo: 1_507
                )
            ]
        )

        let results = detail.playerProfileResults(
            for: rounds.flatMap(\.matches),
            selectedPlayerID: ivanID
        )

        XCTAssertEqual(try XCTUnwrap(results[singlesOneID]).delta, 12)
        XCTAssertEqual(try XCTUnwrap(results[doublesID]).delta, -8)
        XCTAssertEqual(try XCTUnwrap(results[singlesTwoID]).delta, -5)
        XCTAssertEqual(try XCTUnwrap(results[singlesTwoID]).elo, 1_507)
    }

    @MainActor
    func testGroupedHalfResultUsesSettlementMatchCommittedDelta() throws {
        let fixture = makeHalfSessionRounds()
        let displayedMatches = SessionCompletedMatchPresenter.matches(
            playerCount: 4,
            rounds: fixture.rounds
        )
        let settlement = try XCTUnwrap(
            displayedMatches.first { $0.id == fixture.secondHalfIDs[0] }
        )
        let detail = makeDetail(
            singlesPerformance: [
                makePerformance(
                    playerID: ivanID,
                    eloBefore: 1_500,
                    eloAfter: 1_514
                )
            ],
            rounds: fixture.rounds,
            snapshots: [
                SessionPlayerEloSnapshot(
                    matchID: settlement.id,
                    playerID: ivanID,
                    elo: 1_514
                )
            ]
        )

        let result = try XCTUnwrap(
            detail.playerProfileResults(
                for: [settlement],
                selectedPlayerID: ivanID
            )[settlement.id]
        )

        XCTAssertEqual(result.delta, 14)
        XCTAssertEqual(result.elo, 1_514)
    }

    @MainActor
    func testRoundDraftRequiresEveryScoreIncludingExplicitZero() {
        let matches = makeMatches()
        var draft = RoundScoreDraft(matches: matches)

        XCTAssertFalse(draft.isComplete)

        draft.setScore(11, for: matches[0].id, team: 1)
        draft.setScore(8, for: matches[0].id, team: 2)
        draft.setScore(11, for: matches[1].id, team: 1)
        draft.setScore(0, for: matches[1].id, team: 2)

        XCTAssertTrue(draft.isComplete)
        XCTAssertEqual(
            draft.submissions(for: matches)?.last?.team2Score,
            0
        )
    }

    @MainActor
    func testRoundDraftKeepsBackendPayloadInMatchOrder() {
        let matches = makeMatches()
        var draft = RoundScoreDraft(matches: Array(matches.reversed()))

        draft.setScore(9, for: matches[0].id, team: 1)
        draft.setScore(11, for: matches[0].id, team: 2)
        draft.setScore(12, for: matches[1].id, team: 1)
        draft.setScore(10, for: matches[1].id, team: 2)

        let submissions = draft.submissions(for: matches)

        XCTAssertEqual(submissions?.map(\.matchId), matches.map(\.id))
        XCTAssertEqual(submissions?.first?.team1Score, 9)
        XCTAssertEqual(submissions?.last?.team2Score, 10)
    }

    @MainActor
    func testRoundDraftClampsScoresToBackendSafeRange() {
        let match = makeMatches()[0]
        var draft = RoundScoreDraft(matches: [match])

        draft.setScore(-4, for: match.id, team: 1)
        draft.setScore(1_400, for: match.id, team: 2)

        XCTAssertEqual(draft.score(for: match.id, team: 1), 0)
        XCTAssertEqual(draft.score(for: match.id, team: 2), 999)
    }

    @MainActor
    func testEloPerformanceBandUsesFivePointThreshold() {
        XCTAssertEqual(EloPerformanceBand(delta: 5.01), .gain)
        XCTAssertEqual(EloPerformanceBand(delta: 5), .steady)
        XCTAssertEqual(EloPerformanceBand(delta: 0), .steady)
        XCTAssertEqual(EloPerformanceBand(delta: -5), .steady)
        XCTAssertEqual(EloPerformanceBand(delta: -5.01), .loss)
        XCTAssertEqual(EloPerformanceBand(delta: nil), .steady)
    }

    func testCalculatorUsesTheSameDynamicKFactorThresholdsAsTheWebApp() {
        XCTAssertEqual(EloCalculator.kFactor(matchesPlayed: 0), 40)
        XCTAssertEqual(EloCalculator.kFactor(matchesPlayed: 9), 40)
        XCTAssertEqual(EloCalculator.kFactor(matchesPlayed: 10), 32)
        XCTAssertEqual(EloCalculator.kFactor(matchesPlayed: 39), 32)
        XCTAssertEqual(EloCalculator.kFactor(matchesPlayed: 40), 24)
    }

    func testCalculatorProducesExpectedEqualRatingOutcomes() {
        XCTAssertEqual(
            EloCalculator.delta(
                playerElo: 1_500,
                opponentElo: 1_500,
                result: .win,
                matchesPlayed: 0
            ),
            20,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            EloCalculator.delta(
                playerElo: 1_500,
                opponentElo: 1_500,
                result: .draw,
                matchesPlayed: 10
            ),
            0,
            accuracy: 0.000_001
        )
        XCTAssertEqual(
            EloCalculator.delta(
                playerElo: 1_500,
                opponentElo: 1_500,
                result: .loss,
                matchesPlayed: 40
            ),
            -12,
            accuracy: 0.000_001
        )
    }

    func testCalculatorPreservesDecimalPrecision() {
        let delta = EloCalculator.delta(
            playerElo: 1_717.51,
            opponentElo: 1_626.17,
            result: .win,
            matchesPlayed: 219
        )

        XCTAssertEqual(delta, 8.915_954_374, accuracy: 0.000_001)
    }

    @MainActor
    func testExpiringCacheReturnsStaleValueOnlyAsCachedContent() {
        let playerID = UUID()
        let storedAt = Date(timeIntervalSince1970: 1_000)
        let staleDate = storedAt.addingTimeInterval(301)
        var cache = ExpiringCache<UUID, String>(lifetime: 300)

        cache.insert("history", for: playerID, at: storedAt)

        XCTAssertEqual(
            cache.freshValue(
                for: playerID,
                at: storedAt.addingTimeInterval(299)
            ),
            "history"
        )
        XCTAssertNil(cache.freshValue(for: playerID, at: staleDate))
        XCTAssertEqual(cache.cachedValue(for: playerID), "history")
    }

    @MainActor
    func testHistoryPointResolvesOutcomeFromScoreWhenResultFieldIsMissing() {
        let point = PlayerEloHistoryPoint(
            match: 1,
            elo: 1_510,
            date: .now,
            opponent: "Gara",
            delta: 10,
            scoreFor: 3,
            scoreAgainst: 1
        )

        XCTAssertEqual(point.resolvedOutcome, .win)
        XCTAssertEqual(point.formattedScore, "3–1")
    }

    @MainActor
    func testScrubBannerKeepsItsHeightAcrossMatchesAndIdleState() throws {
        let date = Date(timeIntervalSince1970: 1_772_236_800)
        let points: [PlayerEloHistoryPoint?] = [
            nil,
            .init(match: 101, elo: 1_559, date: date, opponent: "Ivan", delta: -1,
                  outcome: .draw, scoreFor: 4, scoreAgainst: 4),
            .init(match: 109, elo: 1_580, date: date, opponent: "Milan", delta: -4,
                  outcome: .loss, scoreFor: 0, scoreAgainst: 5),
            .init(match: 110, elo: 1_595, date: date, opponent: "Aleksandar Veoma Dugačko Ime",
                  delta: 15, scoreFor: 11, scoreAgainst: 9),
            .init(match: 1, elo: 1_500, date: date, opponent: nil, delta: nil),
            .init(match: 2, elo: 1_500, date: date, opponent: "Leo", delta: 0,
                  scoreFor: 0, scoreAgainst: 0)
        ]

        for width: CGFloat in [320, 390] {
            for textSize: DynamicTypeSize in [.large, .xxxLarge, .accessibility1] {
                var idleHeight: CGFloat?
                for point in points {
                    let renderer = ImageRenderer(content:
                        EloScrubBanner(point: point)
                            .frame(width: width)
                            .environment(\.dynamicTypeSize, textSize)
                            .environment(\.colorScheme, .dark)
                    )
                    let image = try XCTUnwrap(renderer.uiImage)
                    if point == nil { idleHeight = image.size.height }
                    XCTAssertEqual(image.size.width, width, accuracy: 0.5)
                    XCTAssertEqual(image.size.height, try XCTUnwrap(idleHeight), accuracy: 0.5)
                    if textSize == .large {
                        XCTAssertEqual(image.size.height, 88, accuracy: 0.5)
                    }
                }

                let renderer = ImageRenderer(content:
                    VStack(spacing: 12) {
                        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                            EloScrubBanner(point: point)
                        }
                    }
                    .frame(width: width)
                    .padding(16)
                    .background(GweiloTheme.background)
                    .environment(\.dynamicTypeSize, textSize)
                    .environment(\.colorScheme, .dark)
                )
                renderer.scale = 2
                let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
                attachment.name = "Scrub banners — \(Int(width))pt — \(textSize)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    @MainActor
    func testEloChartViewportClampsZoomAndKeepsFocusVisible() {
        let viewport = EloChartViewport(
            points: makeEloHistoryPoints(matches: 1...20)
        )

        XCTAssertEqual(viewport.totalSpan, 19)
        XCTAssertEqual(viewport.visibleSpan(from: 19, magnification: 10), 4)
        XCTAssertEqual(viewport.visibleSpan(from: 8, magnification: 1), 8)
        XCTAssertEqual(viewport.visibleSpan(from: 8, magnification: 0.1), 19)
        XCTAssertEqual(
            viewport.leadingPosition(centeredOn: 10, visibleSpan: 4),
            8
        )
        XCTAssertEqual(
            viewport.leadingPosition(centeredOn: 1, visibleSpan: 4),
            1
        )
        XCTAssertEqual(
            viewport.leadingPosition(centeredOn: 20, visibleSpan: 4),
            16
        )
    }

    @MainActor
    func testEloCurveIsSmoothWithoutOvershootingMatchRatings() throws {
        let points = [
            PlayerEloHistoryPoint(
                match: 1,
                elo: 1_500,
                date: .now,
                opponent: "Gara",
                delta: nil
            ),
            PlayerEloHistoryPoint(
                match: 2,
                elo: 1_520,
                date: .now,
                opponent: "Leo",
                delta: 20
            ),
            PlayerEloHistoryPoint(
                match: 3,
                elo: 1_510,
                date: .now,
                opponent: "Miladin",
                delta: -10
            )
        ]

        let segments = EloCurveSampler.segments(
            points: points,
            samplesPerSegment: 4
        )
        let first = try XCTUnwrap(segments.first)
        let second = try XCTUnwrap(segments.last)

        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(first.samples.count, 5)
        XCTAssertEqual(first.samples.first?.elo, 1_500)
        XCTAssertEqual(first.samples.last?.elo, 1_520)
        XCTAssertGreaterThan(first.samples[2].elo, 1_510)
        XCTAssertTrue(first.samples.allSatisfy { (1_500...1_520).contains($0.elo) })
        XCTAssertTrue(second.samples.allSatisfy { (1_510...1_520).contains($0.elo) })
        XCTAssertEqual(first.performanceBand, .gain)
        XCTAssertEqual(second.performanceBand, .loss)
    }

    @MainActor
    func testEloCurveSamplingStaysWithinLargeHistoryBudget() {
        XCTAssertEqual(
            EloCurveSampler.adaptiveSamplesPerSegment(pointCount: 20),
            6
        )
        XCTAssertEqual(
            EloCurveSampler.adaptiveSamplesPerSegment(pointCount: 500),
            1
        )

        let points = (0..<500).map { match in
            PlayerEloHistoryPoint(
                match: match,
                elo: Double(1_500 + match),
                date: .now,
                opponent: nil,
                delta: nil
            )
        }
        let sampled = EloCurveSampler.downsample(points: points)
        XCTAssertEqual(sampled.count, 180)
        XCTAssertEqual(sampled.first?.match, 0)
        XCTAssertEqual(sampled.last?.match, 499)
    }

    @MainActor
    func testAuthSessionRefreshLeeway() {
        let session = AuthSession(
            accessToken: "access",
            refreshToken: "refresh",
            expiresIn: 3_600,
            expiresAt: 10_000,
            user: AuthenticatedUser(id: UUID(), email: "member@example.com")
        )

        XCTAssertFalse(
            session.needsRefresh(
                at: Date(timeIntervalSince1970: 9_800),
                leeway: 90
            )
        )
        XCTAssertTrue(
            session.needsRefresh(
                at: Date(timeIntervalSince1970: 9_920),
                leeway: 90
            )
        )
    }

    @MainActor
    func testSessionManagementRoleComesFromSupabaseAppMetadata() throws {
        let moderatorJSON = """
        {
          "id": "00000000-0000-4000-8000-000000000001",
          "email": "mod@example.com",
          "app_metadata": { "role": "mod", "roles": ["mod"] }
        }
        """
        let memberJSON = """
        {
          "id": "00000000-0000-4000-8000-000000000002",
          "email": "member@example.com",
          "app_metadata": { "role": "user" }
        }
        """

        let moderator = try JSONDecoder().decode(
            AuthenticatedUser.self,
            from: Data(moderatorJSON.utf8)
        )
        let member = try JSONDecoder().decode(
            AuthenticatedUser.self,
            from: Data(memberJSON.utf8)
        )

        XCTAssertTrue(moderator.canManageSessions)
        XCTAssertFalse(moderator.isAdmin)
        XCTAssertFalse(member.canManageSessions)
    }

    @MainActor
    func testRoundSubmissionRequestCarriesWholeRoundToProductionAPI() throws {
        let sessionID = UUID()
        let matches = makeMatches()
        let submissions = [
            RoundMatchScoreSubmission(
                matchId: matches[0].id,
                team1Score: 11,
                team2Score: 7
            ),
            RoundMatchScoreSubmission(
                matchId: matches[1].id,
                team1Score: 9,
                team2Score: 11
            )
        ]
        let configuration = AppConfiguration(
            supabaseURL: URL(string: "https://example.supabase.co")!,
            supabaseAnonKey: "public-anon-key",
            apiBaseURL: URL(string: "https://www.gweilo.lol")!
        )
        let client = GweiloAPIClient(
            configuration: configuration,
            accessToken: "member-access-token"
        )

        let request = try client.makeSubmitRoundRequest(
            sessionID: sessionID,
            roundNumber: 4,
            scores: submissions
        )
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let scores = try XCTUnwrap(json["matchScores"] as? [[String: Any]])

        XCTAssertEqual(
            request.url?.absoluteString,
            "https://www.gweilo.lol/api/sessions/\(sessionID.uuidString)/rounds/4/submit"
        )
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "X-Gweilo-Client"),
            "ios"
        )
        XCTAssertEqual(scores.count, 2)
        XCTAssertEqual(
            scores[0]["matchId"] as? String,
            matches[0].id.uuidString.lowercased()
        )
        XCTAssertEqual(scores[1]["team2Score"] as? Int, 11)
    }

    @MainActor
    func testMatchResultEditRequestCarriesRawScoreToProductionAPI() throws {
        let sessionID = UUID()
        let matchID = UUID()
        let client = makeAPIClient()

        let request = try client.makeEditMatchResultRequest(
            sessionID: sessionID,
            matchID: matchID,
            teamOneScore: 4,
            teamTwoScore: 2,
            reason: "Pogrešno unet drugi deo"
        )
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )

        XCTAssertEqual(
            request.url?.absoluteString,
            "https://www.gweilo.lol/api/sessions/\(sessionID.uuidString.lowercased())/matches/\(matchID.uuidString.lowercased())/edit"
        )
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "X-Gweilo-Client"),
            "ios"
        )
        XCTAssertEqual(json["team1Score"] as? Int, 4)
        XCTAssertEqual(json["team2Score"] as? Int, 2)
        XCTAssertEqual(json["reason"] as? String, "Pogrešno unet drugi deo")
    }

    @MainActor
    func testRoundSubmissionSurfacesDetailedServerFailure() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RoundSubmissionErrorURLProtocol.self]
        let client = GweiloAPIClient(
            configuration: AppConfiguration(
                supabaseURL: URL(string: "https://example.supabase.co")!,
                supabaseAnonKey: "public-anon-key",
                apiBaseURL: URL(string: "https://www.gweilo.lol")!
            ),
            accessToken: "member-access-token",
            session: URLSession(configuration: configuration)
        )

        do {
            _ = try await client.submitRound(
                sessionID: UUID(),
                roundNumber: 1,
                scores: [
                    RoundMatchScoreSubmission(
                        matchId: UUID(),
                        team1Score: 11,
                        team2Score: 7
                    )
                ]
            )
            XCTFail("Expected the server failure to be surfaced.")
        } catch let BackendAPIError.rejected(message) {
            XCTAssertEqual(
                message,
                "Atomic ELO commit failed: ROUND_STATE_CONFLICT"
            )
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    func testRoundSubmissionIdentifiesDeletedSession() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RoundSubmissionErrorURLProtocol.self]
        let client = GweiloAPIClient(
            configuration: AppConfiguration(
                supabaseURL: URL(string: "https://example.supabase.co")!,
                supabaseAnonKey: "public-anon-key",
                apiBaseURL: URL(string: "https://www.gweilo.lol")!
            ),
            accessToken: "member-access-token",
            session: URLSession(configuration: configuration)
        )

        do {
            _ = try await client.submitRound(
                sessionID: UUID(),
                roundNumber: 2,
                scores: [
                    RoundMatchScoreSubmission(
                        matchId: UUID(),
                        team1Score: 11,
                        team2Score: 7
                    )
                ]
            )
            XCTFail("Expected the missing session to be surfaced.")
        } catch let error as BackendAPIError {
            XCTAssertTrue(error.isSessionNotFound)
            XCTAssertEqual(error.localizedDescription, "Termin nije pronađen.")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    @MainActor
    private func makeEloHistoryPoints(
        matches: ClosedRange<Int>
    ) -> [PlayerEloHistoryPoint] {
        matches.map { match in
            PlayerEloHistoryPoint(
                match: match,
                elo: 1_500 + Double(match),
                date: .now,
                opponent: "Opponent \(match)",
                delta: 1
            )
        }
    }

    @MainActor
    func testPlayerHistoryRequestUsesAuthenticatedProductionRoute() throws {
        let playerID = UUID(
            uuidString: "ABCDEFAB-CDEF-ABCD-EFAB-CDEFABCDEFAB"
        )!
        let configuration = AppConfiguration(
            supabaseURL: URL(string: "https://example.supabase.co")!,
            supabaseAnonKey: "public-anon-key",
            apiBaseURL: URL(string: "https://www.gweilo.lol")!
        )
        let client = GweiloAPIClient(
            configuration: configuration,
            accessToken: "member-access-token"
        )

        let request = try client.makePlayerEloHistoryRequest(playerID: playerID)
        let components = try XCTUnwrap(
            URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)
        )

        XCTAssertEqual(components.path, "/api/player/elo-history")
        XCTAssertEqual(
            components.queryItems?.first(where: { $0.name == "playerId" })?.value,
            playerID.uuidString.lowercased()
        )
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
    }

    @MainActor
    func testTopThreeRequestUsesAuthenticatedServerEligibilityRoute() {
        let request = makeAPIClient().makeTopThreeSinglesRequest()

        XCTAssertEqual(request.url?.path, "/api/statistics/top3")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
    }

    @MainActor
    func testStatisticsResponseDrivesEligibilityAndRecentForm() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StatisticsResponseURLProtocol.self]
        let client = GweiloAPIClient(
            configuration: AppConfiguration(
                supabaseURL: URL(string: "https://example.supabase.co")!,
                supabaseAnonKey: "public-anon-key",
                apiBaseURL: URL(string: "https://www.gweilo.lol")!
            ),
            accessToken: "member-access-token",
            session: URLSession(configuration: configuration)
        )

        let rankings = try await client.fetchRankings()

        XCTAssertEqual(rankings.singles.map(\.name), ["Ivan"])
        XCTAssertEqual(rankings.singles.first?.recentForm, [8, -7, 3])
        XCTAssertEqual(rankings.doublesTeams.first?.name, "Ivan + Gara")
        XCTAssertEqual(rankings.eligibility.singles.minimumMatches, 15)
        XCTAssertEqual(rankings.eligibility.singles.maximumInactivityDays, 28)
        XCTAssertEqual(rankings.eligibility.doublesTeams.minimumMatches, 6)
    }

    @MainActor
    func testStatisticsRequestUsesAuthenticatedSharedRankingRoute() {
        let request = makeAPIClient().makeStatisticsRequest()

        XCTAssertEqual(request.url?.path, "/api/statistics")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
    }

    @MainActor
    func testHeadToHeadRequestUsesBothPlayerIDs() throws {
        let playerID = UUID(
            uuidString: "ABCDEFAB-CDEF-ABCD-EFAB-CDEFABCDEFAB"
        )!
        let opponentID = UUID(
            uuidString: "FEDCBAFE-DCBA-FEDC-BAFE-DCBAFEDCBAFE"
        )!
        let client = makeAPIClient()

        let request = try client.makeHeadToHeadRequest(
            playerID: playerID,
            opponentID: opponentID
        )
        let components = try XCTUnwrap(
            URLComponents(url: XCTUnwrap(request.url), resolvingAgainstBaseURL: false)
        )

        XCTAssertEqual(
            components.path,
            "/api/player/\(playerID.uuidString.lowercased())/head-to-head"
        )
        XCTAssertEqual(
            components.queryItems?.first(where: { $0.name == "opponentId" })?.value,
            opponentID.uuidString.lowercased()
        )
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
    }

    @MainActor
    func testHeadToHeadResponseDecodesProductionFieldNames() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeadToHeadResponseURLProtocol.self]
        let client = GweiloAPIClient(
            configuration: AppConfiguration(
                supabaseURL: URL(string: "https://example.supabase.co")!,
                supabaseAnonKey: "public-anon-key",
                apiBaseURL: URL(string: "https://www.gweilo.lol")!
            ),
            accessToken: "member-access-token",
            session: URLSession(configuration: configuration)
        )

        let result = try await client.fetchHeadToHead(
            playerID: ivanID,
            opponentID: garaID
        )

        XCTAssertEqual(result.player.name, "Ivan")
        XCTAssertEqual(result.player.wins, 18)
        XCTAssertEqual(result.player.setsWon, 67)
        XCTAssertEqual(result.opponent.losses, 18)
        XCTAssertEqual(result.totalMatches, 30)
    }

    @MainActor
    func testDoublesTeamRequestsUseAuthenticatedProductionRoutes() {
        let teamID = UUID(
            uuidString: "ABCDEFAB-CDEF-ABCD-EFAB-CDEFABCDEFAB"
        )!
        let client = makeAPIClient()

        let profileRequest = client.makeDoublesTeamProfileRequest(teamID: teamID)
        let historyRequest = client.makeDoublesTeamEloHistoryRequest(teamID: teamID)

        XCTAssertEqual(
            profileRequest.url?.path,
            "/api/team/\(teamID.uuidString.lowercased())"
        )
        XCTAssertEqual(
            historyRequest.url?.path,
            "/api/team/\(teamID.uuidString.lowercased())/elo-history"
        )
        XCTAssertEqual(
            profileRequest.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
        XCTAssertEqual(
            historyRequest.value(forHTTPHeaderField: "Authorization"),
            "Bearer member-access-token"
        )
    }

    @MainActor
    func testSessionDraftKeepsSelectionOrderAndPlayerLimit() {
        var draft = SessionCreationDraft()
        draft.setPlayerCount(2)
        let players = [
            SessionCreationPlayer(
                id: ivanID,
                name: "Ivan",
                avatarURL: nil,
                elo: 1_700
            ),
            SessionCreationPlayer(
                id: garaID,
                name: "Gara",
                avatarURL: nil,
                elo: 1_600
            ),
            SessionCreationPlayer(
                id: leoID,
                name: "Leo",
                avatarURL: nil,
                elo: 1_500
            )
        ]

        players.forEach { draft.toggle($0) }

        XCTAssertEqual(draft.selectedPlayers.map(\.id), [ivanID, garaID])
        XCTAssertTrue(draft.canPreview)
        XCTAssertEqual(draft.selectionNumber(for: garaID), 2)

        draft.toggle(players[0])

        XCTAssertEqual(draft.selectedPlayers.map(\.id), [garaID])
        XCTAssertFalse(draft.canPreview)
    }

    @MainActor
    func testAutomaticSessionSizeFollowsSelectionAndCapsAtSix() {
        var draft = SessionCreationDraft(automaticallyCountsPlayers: true)
        let players = makeCreationPlayers(count: 7)
        XCTAssertEqual(draft.playerCount, 0)
        XCTAssertFalse(draft.canPreview)

        for (index, player) in players.enumerated() {
            draft.toggle(player)
            let expectedCount = min(index + 1, 6)
            XCTAssertEqual(draft.playerCount, expectedCount)
            XCTAssertEqual(draft.canPreview, expectedCount >= 2)
            XCTAssertEqual(draft.isSelectionFull, expectedCount == 6)
        }
        XCTAssertEqual(draft.selectedPlayers.map(\.id), players.prefix(6).map(\.id))

        draft.toggle(players[0])
        XCTAssertEqual(draft.playerCount, 5)
        XCTAssertFalse(draft.isSelectionFull)
        draft.toggle(players[6])
        XCTAssertEqual(draft.playerCount, 6)
        XCTAssertEqual(draft.selectedPlayers.last?.id, players[6].id)
    }

    @MainActor
    func testAutomaticSessionSizeIncludesGuestsAndRemovals() {
        var draft = SessionCreationDraft(automaticallyCountsPlayers: true)
        draft.addPlaceholder(named: "  ")
        XCTAssertEqual(draft.playerCount, 0)
        draft.addPlaceholder(named: "Ana")
        XCTAssertEqual(draft.playerCount, 1)
        XCTAssertFalse(draft.canPreview)
        draft.addPlaceholder(named: "Mika")
        XCTAssertEqual(draft.playerCount, 2)
        XCTAssertTrue(draft.canPreview)

        draft.removeSelectedPlayer(at: 0)
        XCTAssertEqual(draft.playerCount, 1)
        XCTAssertEqual(draft.selectedPlayers.first?.name, "Mika")
        XCTAssertFalse(draft.canPreview)
        draft.removeSelectedPlayer(at: 99)
        XCTAssertEqual(draft.playerCount, 1)
    }

    @MainActor
    func testAutomaticSessionSizeAdaptsTeamsAndPreservesFormatPreferences() {
        var draft = SessionCreationDraft(automaticallyCountsPlayers: true)
        let players = makeCreationPlayers(count: 6)
        players.forEach { draft.toggle($0) }
        XCTAssertTrue(draft.usesDoublesTeams)
        XCTAssertEqual(draft.doublesTeams.map(\.count), [2, 2, 2])
        draft.sixPlayerFormat = .singles
        draft.removeSelectedPlayer(at: 5)
        draft.removeSelectedPlayer(at: 4)
        XCTAssertEqual(draft.playerCount, 4)
        XCTAssertEqual(draft.selectedFormat, .mixed)
        draft.toggle(players[4])
        draft.toggle(players[5])
        XCTAssertEqual(draft.selectedFormat, .singles)
        XCTAssertFalse(draft.usesDoublesTeams)
        XCTAssertTrue(draft.canPreview)
    }

    @MainActor
    func testSessionDraftDecodesLegacyAndAutomaticSelectionModes() throws {
        let players = makeCreationPlayers(count: 3)
        var automatic = SessionCreationDraft(automaticallyCountsPlayers: true)
        automatic.toggle(players[0])
        var restored = try JSONDecoder().decode(
            SessionCreationDraft.self, from: JSONEncoder().encode(automatic)
        )
        restored.toggle(players[1])
        XCTAssertEqual(restored.playerCount, 2)
        XCTAssertTrue(restored.canPreview)

        let fixed = SessionCreationDraft(playerCount: 2)
        var legacyJSON = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(fixed)) as? [String: Any]
        )
        legacyJSON.removeValue(forKey: "automaticallyCountsPlayers")
        var legacy = try JSONDecoder().decode(
            SessionCreationDraft.self,
            from: JSONSerialization.data(withJSONObject: legacyJSON)
        )
        players.forEach { legacy.toggle($0) }
        XCTAssertEqual(legacy.playerCount, 2)
        XCTAssertEqual(legacy.selectedPlayers.count, 2)
        XCTAssertTrue(legacy.canPreview)
    }

    @MainActor
    func testSessionDraftAddsNamedAccountlessPlaceholder() throws {
        var draft = SessionCreationDraft()
        draft.setPlayerCount(2)

        draft.addPlaceholder(named: "  Visiting Ana  ")

        let placeholder = try XCTUnwrap(draft.selectedPlayers.first)
        XCTAssertEqual(placeholder.name, "Visiting Ana")
        XCTAssertTrue(placeholder.isPlaceholder)
        XCTAssertNil(placeholder.avatarURL)
        XCTAssertNil(placeholder.elo)
    }

    @MainActor
    func testSixPlayerDraftBuildsDoublesTeamsFromSelectionOrder() {
        var draft = SessionCreationDraft()
        draft.setPlayerCount(6)
        let players = makeCreationPlayers(count: 6)

        players.forEach { draft.toggle($0) }

        XCTAssertEqual(
            draft.doublesTeams.map { $0.map(\.id) },
            [
                [players[0].id, players[1].id],
                [players[2].id, players[3].id],
                [players[4].id, players[5].id]
            ]
        )

        draft.removeSelectedPlayer(at: 1)

        XCTAssertEqual(
            draft.doublesTeams[0].map(\.id),
            [players[0].id, players[2].id]
        )
    }

    @MainActor
    func testSixPlayerSinglesDraftDoesNotBuildDoublesTeams() {
        var draft = SessionCreationDraft()
        draft.setPlayerCount(6)
        makeCreationPlayers(count: 6).forEach { draft.toggle($0) }

        XCTAssertEqual(draft.doublesTeams.count, 3)

        draft.sixPlayerFormat = .singles

        XCTAssertTrue(draft.canPreview)
        XCTAssertFalse(draft.usesDoublesTeams)
        XCTAssertTrue(draft.doublesTeams.isEmpty)
        XCTAssertTrue(draft.players(inDoublesTeam: 0).isEmpty)
        XCTAssertTrue(draft.players(inDoublesTeam: 2).isEmpty)
        XCTAssertEqual(draft.selectedFormat, .singles)
    }

    @MainActor
    func testFirstRoundSwapsPreserveCoverageAndFixedPhasesForEveryFormat() throws {
        for count in 2...6 {
            for format in [FourPlayerSessionFormat.mixed, .singles] {
                let preview = makeFirstRoundEditingPreview(count: count, format: format)
                let first = try XCTUnwrap(preview.rounds.first)
                let originalCoverage = firstRoundEditingCoverage(preview)
                let fixedRounds = preview.rounds.filter { $0.matches.contains { $0.type == .doubles } || $0.isDynamic == true }
                for source in preview.players {
                    for target in preview.players where source.id != target.id {
                        let desired = first.matches.map { match in
                            match.players.map { player in
                                player.id == source.id ? target.id : player.id == target.id ? source.id : player.id
                            }
                        }
                        let forbidden = count == 6 && format == .mixed
                            ? Set(stride(from: 0, to: 6, by: 2).map { Set([preview.players[$0].id, preview.players[$0 + 1].id]) })
                            : []
                        if desired.contains(where: { forbidden.contains(Set($0)) }) {
                            XCTAssertThrowsError(try SessionFirstRoundEditor.swapping(source.id, with: target.id, in: preview))
                            continue
                        }
                        let edited = try SessionFirstRoundEditor.swapping(source.id, with: target.id, in: preview)
                        XCTAssertEqual(edited.rounds[0].matches.map { $0.players.map(\.id) }, desired)
                        XCTAssertEqual(firstRoundEditingCoverage(edited), originalCoverage, "\(count) players, \(format)")
                        XCTAssertEqual(edited.players, preview.players)
                        XCTAssertEqual(edited.rounds.count, preview.rounds.count)
                        for round in edited.rounds {
                            let ids = round.matches.flatMap(\.players).map(\.id)
                            XCTAssertEqual(Set(ids).count, ids.count, "Player appears twice in round \(round.roundNumber)")
                        }
                        for fixed in fixedRounds {
                            XCTAssertEqual(edited.rounds.first { $0.id == fixed.id }, fixed)
                        }
                        // Subsequent edits must operate on the latest schedule too.
                        let restored = try SessionFirstRoundEditor.swapping(target.id, with: source.id, in: edited)
                        XCTAssertEqual(restored.rounds[0], first)
                        XCTAssertEqual(firstRoundEditingCoverage(restored), originalCoverage)
                    }
                }
            }
        }
    }

    @MainActor
    func testFirstRoundRestingPlayerCanSwapIntoOpeningMatch() throws {
        for count in [3, 5] {
            let preview = makeFirstRoundEditingPreview(count: count, format: .singles)
            let playing = preview.rounds[0].matches.flatMap(\.players)
            let resting = try XCTUnwrap(preview.players.first { !playing.contains($0) })
            let edited = try SessionFirstRoundEditor.swapping(resting.id, with: playing[0].id, in: preview)
            let nowPlaying = edited.rounds[0].matches.flatMap(\.players)
            XCTAssertTrue(nowPlaying.contains(resting))
            XCTAssertFalse(nowPlaying.contains(playing[0]))
        }
    }

    @MainActor
    func testFirstRoundEditedScheduleIsSentUnchangedOnCreation() throws {
        let preview = makeFirstRoundEditingPreview(count: 6, format: .mixed)
        let edited = try SessionFirstRoundEditor.swapping(preview.players[0].id, with: preview.players[1].id, in: preview)
        var draft = SessionCreationDraft(playerCount: 6)
        preview.players.forEach { draft.toggle($0) }
        let request = try makeAPIClient().makeCreateSessionRequest(from: draft, preview: edited)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let rounds = try XCTUnwrap(json["rounds"] as? [[String: Any]])
        let matches = try XCTUnwrap(rounds[0]["matches"] as? [[String: Any]])
        let ids = matches.map { ($0["players"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? [] }
        XCTAssertEqual(ids, edited.rounds[0].matches.map { $0.players.map { $0.id.uuidString } })
    }

    @MainActor
    private func firstRoundEditingCoverage(_ preview: SessionSchedulePreview) -> [String: Int] {
        var coverage: [String: Int] = [:]
        for match in preview.rounds.flatMap(\.matches) where match.type == .singles {
            coverage[matchupKey(match.players[0].id, match.players[1].id), default: 0] += 1
        }
        return coverage
    }

    @MainActor
    private func makeFirstRoundEditingPreview(count: Int, format: FourPlayerSessionFormat) -> SessionSchedulePreview {
        let players = makeCreationPlayers(count: count)
        func round(_ number: Int, _ pairs: [[Int]]) -> SessionScheduleRound {
            SessionScheduleRound(id: String(number), roundNumber: number, matches: pairs.map {
                SessionScheduleMatch(type: .singles, players: $0.map { players[$0] })
            }, isDynamic: nil)
        }
        var rounds: [SessionScheduleRound] = []
        if count == 6 && format == .mixed {
            let pairings = [
                [[0, 2], [1, 4], [3, 5]], [[0, 3], [1, 5], [2, 4]],
                [[0, 4], [1, 3], [2, 5]], [[0, 5], [1, 2], [3, 4]]
            ]
            rounds = pairings.enumerated().map { round($0.offset + 1, $0.element) }
            rounds += makeSixPlayerSchedulePreview(players: players).rounds.filter { $0.roundNumber >= 5 }
        } else {
            // Circle rotation, including a bye for odd player counts.
            var slots = Array(0..<count)
            if count % 2 == 1 { slots.append(-1) }
            for number in 1..<slots.count {
                let pairs = (0..<(slots.count / 2)).map { [slots[$0], slots[slots.count - 1 - $0]] }
                    .filter { !$0.contains(-1) }
                rounds.append(round(number, pairs))
                slots.insert(slots.removeLast(), at: 1)
            }
            if count == 5 || ((count == 4 || count == 6) && format == .singles) {
                let offset = rounds.count
                rounds += rounds.map { original in
                    SessionScheduleRound(id: String(original.roundNumber + offset), roundNumber: original.roundNumber + offset, matches: original.matches, isDynamic: nil)
                }
            } else if count == 4 {
                for (index, order) in [[0, 1, 2, 3], [0, 2, 1, 3], [0, 3, 1, 2]].enumerated() {
                    rounds.append(SessionScheduleRound(id: String(index + 4), roundNumber: index + 4, matches: [SessionScheduleMatch(type: .doubles, players: order.map { players[$0] })], isDynamic: nil))
                }
            }
        }
        return SessionSchedulePreview(playerCount: count, players: players, rounds: rounds, fourPlayerFormat: format)
    }

    @MainActor
    func testSixPlayerRandomizerPreservesTeamsAndDynamicRounds() {
        let players = makeCreationPlayers(count: 6)
        let preview = makeSixPlayerSchedulePreview(players: players)

        let randomized = SessionScheduleRandomizer.preservingFixedTeams(
            in: preview
        )

        XCTAssertEqual(randomized.players.map(\.id), players.map(\.id))
        XCTAssertEqual(
            randomized.rounds.filter { $0.roundNumber >= 5 },
            preview.rounds.filter { $0.roundNumber >= 5 }
        )

        let partnerKeys = stride(from: 0, to: 6, by: 2).map {
            matchupKey(players[$0].id, players[$0 + 1].id)
        }
        let singlesKeys = randomized.rounds
            .filter { $0.roundNumber <= 4 }
            .flatMap(\.matches)
            .map {
                matchupKey($0.players[0].id, $0.players[1].id)
            }

        XCTAssertEqual(Set(singlesKeys).count, 12)
        XCTAssertTrue(Set(singlesKeys).isDisjoint(with: Set(partnerKeys)))
        XCTAssertEqual(randomized.rounds[5].dynamicNote?.title, "Dynamic")
    }

    @MainActor
    func testCreateSessionRequestSendsPreviewedScheduleAndIdempotencyKey() throws {
        var draft = SessionCreationDraft()
        draft.setPlayerCount(2)
        let ivan = SessionCreationPlayer(
            id: ivanID,
            name: "Ivan",
            avatarURL: URL(string: "https://example.com/ivan.jpg"),
            elo: 1_700
        )
        let gara = SessionCreationPlayer(
            id: garaID,
            name: "Gara",
            avatarURL: nil,
            elo: 1_600
        )
        draft.toggle(ivan)
        draft.toggle(gara)
        let preview = SessionSchedulePreview(
            playerCount: 2,
            players: [gara, ivan],
            rounds: [
                SessionScheduleRound(
                    id: "1",
                    roundNumber: 1,
                    matches: [
                        SessionScheduleMatch(
                            type: .singles,
                            players: [gara, ivan]
                        )
                    ],
                    isDynamic: nil
                )
            ],
            fourPlayerFormat: .mixed
        )

        let request = try makeAPIClient().makeCreateSessionRequest(
            from: draft,
            preview: preview
        )
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )
        let players = try XCTUnwrap(json["players"] as? [[String: Any]])
        let rounds = try XCTUnwrap(json["rounds"] as? [[String: Any]])

        XCTAssertEqual(request.url?.path, "/api/sessions")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Idempotency-Key"),
            draft.idempotencyKey.uuidString.lowercased()
        )
        XCTAssertEqual(json["fourPlayerFormat"] as? String, "mixed")
        XCTAssertNil(json["createdAt"])
        XCTAssertEqual(rounds.count, 1)
        XCTAssertEqual(players.map { $0["id"] as? String }, [
            garaID.uuidString,
            ivanID.uuidString
        ])
    }

    @MainActor
    func testSessionRequestsExcludeEmbeddedAvatarsAndKeepPreviewedPairings() throws {
        let embeddedAvatar = try XCTUnwrap(URL(string: "data:image/jpeg;base64," + String(repeating: "A", count: 2_145_000)))
        let players = makeCreationPlayers(count: 6).enumerated().map { index, player in
            SessionCreationPlayer(
                id: player.id, name: player.name,
                avatarURL: index == 0 ? embeddedAvatar : player.avatarURL,
                elo: player.elo, isPlaceholder: player.isPlaceholder
            )
        }
        var draft = SessionCreationDraft(playerCount: 6)
        players.forEach { draft.toggle($0) }
        let preview = makeSixPlayerSchedulePreview(players: players)
        let request = try makeAPIClient().makeCreateSessionRequest(from: draft, preview: preview)
        let data = try XCTUnwrap(request.httpBody)
        XCTAssertLessThan(data.count, 20_000)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let requestPlayers = try XCTUnwrap(json["players"] as? [[String: Any]])
        XCTAssertTrue(requestPlayers.allSatisfy { $0["avatar"] == nil })
        let rounds = try XCTUnwrap(json["rounds"] as? [[String: Any]])
        for (encoded, original) in zip(rounds, preview.rounds) {
            let matches = try XCTUnwrap(encoded["matches"] as? [[String: Any]])
            let pairings = try matches.map { match in
                let players = try XCTUnwrap(match["players"] as? [[String: Any]])
                XCTAssertTrue(players.allSatisfy { $0["avatar"] == nil })
                return players.compactMap { $0["id"] as? String }
            }
            XCTAssertEqual(pairings, original.matches.map { $0.players.map { $0.id.uuidString } })
        }
        let previewRequest = try makeAPIClient().makeSessionPreviewRequest(players: players, format: .mixed)
        XCTAssertLessThan(try XCTUnwrap(previewRequest.httpBody).count, 2_000)
        XCTAssertEqual(preview.players.first?.avatarURL, embeddedAvatar)
    }

    @MainActor
    func testSixPlayerPreviewRequestSendsSinglesFormat() throws {
        let players = makeCreationPlayers(count: 6)
        let request = try makeAPIClient().makeSessionPreviewRequest(
            players: players,
            format: .singles
        )
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: body) as? [String: Any]
        )

        XCTAssertEqual(json["sixPlayerFormat"] as? String, "singles")
        XCTAssertEqual(json["fourPlayerFormat"] as? String, "singles")
    }

    @MainActor
    func testSessionPlayerListExcludesGuests() {
        let request = makeAPIClient().makeAvailableSessionPlayersRequest()
        let components = URLComponents(
            url: request.url!,
            resolvingAgainstBaseURL: false
        )

        XCTAssertEqual(components?.path, "/api/sessions/players")
    }

    @MainActor
    func testCreatedSessionSummaryCanOpenBeforeRefreshCompletes() {
        var draft = SessionCreationDraft()
        draft.setPlayerCount(3)
        let startedAt = Date.now
        let result = CreatedSessionResult(
            sessionId: UUID(),
            message: "Created",
            rounds: [
                SessionScheduleRound(
                    id: "1",
                    roundNumber: 1,
                    matches: [],
                    isDynamic: nil
                ),
                SessionScheduleRound(
                    id: "2",
                    roundNumber: 2,
                    matches: [],
                    isDynamic: nil
                ),
                SessionScheduleRound(
                    id: "3",
                    roundNumber: 3,
                    matches: [],
                    isDynamic: nil
                )
            ]
        )

        let summary = result.makeSummary(for: draft)

        XCTAssertEqual(summary.id, result.sessionId)
        XCTAssertEqual(summary.playerCount, 3)
        XCTAssertEqual(summary.currentRound, 1)
        XCTAssertEqual(summary.totalRounds, 3)
        XCTAssertEqual(summary.status, .active)
        XCTAssertGreaterThanOrEqual(summary.createdAt, startedAt)
        XCTAssertLessThanOrEqual(summary.createdAt, .now)
    }

    private func makeMatches() -> [SessionMatch] {
        [
            SessionMatch(
                id: UUID(),
                roundNumber: 4,
                type: .doubles,
                order: 1,
                playerIDs: [ivanID, garaID, leoID, miladinID],
                isCompleted: false,
                teamOneScore: nil,
                teamTwoScore: nil
            ),
            SessionMatch(
                id: UUID(),
                roundNumber: 4,
                type: .singles,
                order: 2,
                playerIDs: [ivanID, leoID],
                isCompleted: false,
                teamOneScore: nil,
                teamTwoScore: nil
            )
        ]
    }

    private func makeCreationPlayers(
        count: Int
    ) -> [SessionCreationPlayer] {
        (1...count).map { index in
            SessionCreationPlayer(
                id: UUID(
                    uuidString: String(
                        format: "00000000-0000-0000-0000-%012d",
                        index
                    )
                )!,
                name: "Player \(index)",
                avatarURL: nil,
                elo: 1_500 + index
            )
        }
    }

    @MainActor
    private func makeSixPlayerSchedulePreview(
        players: [SessionCreationPlayer]
    ) -> SessionSchedulePreview {
        let placeholderRounds = (1...4).map {
            SessionScheduleRound(
                id: "\($0)",
                roundNumber: $0,
                matches: [
                    SessionScheduleMatch(
                        type: .singles,
                        players: [players[0], players[2]]
                    )
                ],
                isDynamic: nil
            )
        }
        let mixedRounds = [
            SessionScheduleRound(
                id: "5",
                roundNumber: 5,
                matches: [
                    SessionScheduleMatch(
                        type: .doubles,
                        players: Array(players[0...3])
                    ),
                    SessionScheduleMatch(
                        type: .singles,
                        players: Array(players[4...5])
                    )
                ],
                isDynamic: nil
            ),
            SessionScheduleRound(
                id: "6",
                roundNumber: 6,
                matches: [
                    SessionScheduleMatch(
                        type: .doubles,
                        players: [
                            players[0], players[1],
                            players[4], players[5]
                        ]
                    ),
                    SessionScheduleMatch(
                        type: .singles,
                        players: Array(players[2...3])
                    )
                ],
                isDynamic: true,
                dynamicNote: SessionScheduleDynamicNote(
                    title: "Dynamic",
                    description: "Round five decides this round."
                )
            ),
            SessionScheduleRound(
                id: "7",
                roundNumber: 7,
                matches: [
                    SessionScheduleMatch(
                        type: .doubles,
                        players: [
                            players[2], players[3],
                            players[4], players[5]
                        ]
                    ),
                    SessionScheduleMatch(
                        type: .singles,
                        players: Array(players[0...1])
                    )
                ],
                isDynamic: true
            )
        ]

        return SessionSchedulePreview(
            playerCount: 6,
            players: players,
            rounds: placeholderRounds + mixedRounds,
            fourPlayerFormat: .mixed
        )
    }

    private func matchupKey(_ first: UUID, _ second: UUID) -> String {
        [first.uuidString, second.uuidString]
            .sorted()
            .joined(separator: ":")
    }

    private func makeHalfSessionRounds(
        firstSettlementCompleted: Bool = true
    ) -> (
        rounds: [SessionRound],
        firstHalfIDs: [UUID],
        secondHalfIDs: [UUID]
    ) {
        let pairings = [
            [ivanID, garaID],
            [leoID, miladinID],
            [ivanID, leoID],
            [garaID, miladinID],
            [ivanID, miladinID],
            [garaID, leoID]
        ]
        let firstHalfIDs = pairings.map { _ in UUID() }
        let secondHalfIDs = pairings.map { _ in UUID() }

        let firstHalfRounds = (0..<3).map { roundIndex in
            SessionRound(
                number: roundIndex + 1,
                matches: (0..<2).map { matchOrder in
                    let index = roundIndex * 2 + matchOrder
                    return SessionMatch(
                        id: firstHalfIDs[index],
                        roundNumber: roundIndex + 1,
                        type: .singles,
                        order: matchOrder,
                        playerIDs: pairings[index],
                        isCompleted: true,
                        teamOneScore: 3,
                        teamTwoScore: 1
                    )
                },
                restingPlayers: []
            )
        }

        let secondHalfRounds = (0..<3).map { roundIndex in
            SessionRound(
                number: roundIndex + 4,
                matches: (0..<2).map { matchOrder in
                    let index = roundIndex * 2 + matchOrder
                    let isFirstSettlement = index == 0
                    return SessionMatch(
                        id: secondHalfIDs[index],
                        roundNumber: roundIndex + 4,
                        type: .singles,
                        order: matchOrder,
                        playerIDs: isFirstSettlement
                            ? Array(pairings[index].reversed())
                            : pairings[index],
                        isCompleted: isFirstSettlement
                            ? firstSettlementCompleted
                            : true,
                        teamOneScore: isFirstSettlement
                            && !firstSettlementCompleted ? nil : 2,
                        teamTwoScore: isFirstSettlement
                            && !firstSettlementCompleted ? nil : 3
                    )
                },
                restingPlayers: []
            )
        }

        return (
            firstHalfRounds + secondHalfRounds,
            firstHalfIDs,
            secondHalfIDs
        )
    }

    private func makeAPIClient() -> GweiloAPIClient {
        GweiloAPIClient(
            configuration: AppConfiguration(
                supabaseURL: URL(string: "https://example.supabase.co")!,
                supabaseAnonKey: "public-anon-key",
                apiBaseURL: URL(string: "https://www.gweilo.lol")!
            ),
            accessToken: "member-access-token"
        )
    }

    @MainActor
    private func makeDetail(
        singlesPerformance: [SessionPlayerPerformance] = [],
        doublesPerformance: [SessionPlayerPerformance] = [],
        rounds: [SessionRound] = [],
        snapshots: [SessionPlayerEloSnapshot] = []
    ) -> SessionDetail {
        SessionDetail(
            session: SessionSummary(
                id: UUID(),
                createdAt: .now,
                playerCount: 4,
                status: .completed,
                currentRound: nil,
                totalRounds: 1,
                singlesMatches: 0,
                doublesMatches: 1,
                bestPlayer: nil,
                bestDelta: nil,
                worstPlayer: nil,
                worstDelta: nil
            ),
            participants: [
                SessionParticipant(id: ivanID, name: "Ivan", avatarURL: nil, team: nil),
                SessionParticipant(id: garaID, name: "Gara", avatarURL: nil, team: nil),
                SessionParticipant(id: leoID, name: "Leo", avatarURL: nil, team: nil),
                SessionParticipant(id: miladinID, name: "Miladin", avatarURL: nil, team: nil)
            ],
            singlesPerformance: singlesPerformance,
            doublesPlayerPerformance: doublesPerformance,
            doublesTeamPerformance: [],
            rounds: rounds,
            playerEloSnapshots: snapshots
        )
    }

    private func makePerformance(
        playerID: UUID,
        eloBefore: Double,
        eloAfter: Double
    ) -> SessionPlayerPerformance {
        SessionPlayerPerformance(
            playerID: playerID,
            matchesPlayed: 1,
            wins: 1,
            losses: 0,
            draws: 0,
            eloBefore: eloBefore,
            eloAfter: eloAfter,
            eloChange: eloAfter - eloBefore
        )
    }
}

private final class RoundSubmissionErrorURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let isMissingSession = request.url?.path.contains("/rounds/2/") == true
        let statusCode = isMissingSession ? 404 : 500
        let body = isMissingSession
            ? #"{"error":"Session not found"}"#
            : #"{"error":"Internal server error","details":"Atomic ELO commit failed: ROUND_STATE_CONFLICT"}"#
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: statusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!

        client?.urlProtocol(
            self,
            didReceive: response,
            cacheStoragePolicy: .notAllowed
        )
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class HeadToHeadResponseURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = """
        {
          "player1": {
            "id": "00000000-0000-0000-0000-000000000001",
            "display_name": "Ivan",
            "avatar": null,
            "elo": 1717.51,
            "wins": 18,
            "losses": 11,
            "draws": 1,
            "setsWon": 67,
            "setsLost": 49
          },
          "player2": {
            "id": "00000000-0000-0000-0000-000000000002",
            "display_name": "Gara",
            "avatar": null,
            "elo": 1626.17,
            "wins": 11,
            "losses": 18,
            "draws": 1,
            "setsWon": 49,
            "setsLost": 67
          },
          "totalMatches": 30
        }
        """
        let data = Data(body.utf8)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!

        client?.urlProtocol(
            self,
            didReceive: response,
            cacheStoragePolicy: .notAllowed
        )
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class StatisticsResponseURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        let body = """
        {
          "singles": [{
            "player_id": "00000000-0000-0000-0000-000000000001",
            "display_name": "Ivan",
            "avatar": null,
            "matches_played": 219,
            "wins": 132,
            "losses": 77,
            "draws": 10,
            "elo": 1717.51,
            "rank_duration_days": 12,
            "recent_form": [8, -7, 3]
          }],
          "doublesPlayers": [],
          "doublesTeams": [{
            "team_id": "00000000-0000-0000-0000-000000000010",
            "player1": {
              "id": "00000000-0000-0000-0000-000000000001",
              "display_name": "Ivan",
              "avatar": null
            },
            "player2": {
              "id": "00000000-0000-0000-0000-000000000002",
              "display_name": "Gara",
              "avatar": null
            },
            "matches_played": 30,
            "wins": 18,
            "losses": 11,
            "draws": 1,
            "elo": 1642,
            "rank_duration_days": 5,
            "recent_form": [9, -2, 7]
          }],
          "eligibility": {
            "singles": {
              "minimumMatches": 15,
              "maximumInactivityDays": 28
            },
            "doublesPlayers": {
              "minimumMatches": 6,
              "maximumInactivityDays": 56
            },
            "doublesTeams": {
              "minimumMatches": 6,
              "maximumInactivityDays": 56
            }
          }
        }
        """
        let data = Data(body.utf8)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!

        client?.urlProtocol(
            self,
            didReceive: response,
            cacheStoragePolicy: .notAllowed
        )
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
