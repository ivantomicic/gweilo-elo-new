import ActivityKit
import Foundation
import SwiftUI
import WidgetKit

private enum LiveActivityStyle {
    static let accent = Color(red: 0.56, green: 0.40, blue: 0.98)
    static let live = Color(red: 0.73, green: 0.94, blue: 0.22)
    static let text = Color.white
    static let secondaryText = Color.white.opacity(0.62)
    static let fill = Color.white.opacity(0.10)
    static let background = Color(red: 0.055, green: 0.05, blue: 0.072)
}

struct GweiloSessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GweiloSessionActivityAttributes.self) {
            context in
            LockScreenSessionView(state: context.state)
                .activityBackgroundTint(LiveActivityStyle.background)
                .activitySystemActionForegroundColor(LiveActivityStyle.text)
                .widgetURL(sessionURL(context.attributes.sessionID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    RoundHeading(state: context.state, compact: true)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    SessionSignature(isLive: context.state.status == "active")
                }

                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.status == "active" {
                        MatchupList(matchups: context.state.matchups)
                    } else {
                        FinishedSessionContent(state: context.state, compact: true)
                    }
                }
            } compactLeading: {
                CompactLiveMark()
            } compactTrailing: {
                Text("\(context.state.currentRound)/\(context.state.totalRounds)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(LiveActivityStyle.text)
                    .accessibilityLabel(
                        "Runda \(context.state.currentRound) od \(context.state.totalRounds)"
                    )
            } minimal: {
                MinimalLiveMark()
            }
            .widgetURL(sessionURL(context.attributes.sessionID))
            .keylineTint(LiveActivityStyle.accent)
            .contentMargins(.horizontal, 24, for: .expanded)
        }
    }

    private func sessionURL(_ sessionID: String) -> URL? {
        URL(string: "gweilo://session/\(sessionID)")
    }
}

private struct LockScreenSessionView: View {
    let state: GweiloSessionActivityAttributes.ContentState

    var body: some View {
        Group {
            if state.status == "active" {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .firstTextBaseline) {
                        RoundHeading(state: state)
                        Spacer(minLength: 8)
                        SessionSignature(isLive: true)
                    }

                    if state.currentRound < state.totalRounds,
                       let next = state.nextMatchups, !next.isEmpty {
                        ViewThatFits(in: .vertical) {
                            VStack(alignment: .leading, spacing: 7) {
                                currentMatchups
                                NextRoundFooter(matchups: next)
                            }
                            .fixedSize(horizontal: false, vertical: true)

                            currentMatchups
                        }
                    } else {
                        currentMatchups
                    }
                }
            } else {
                FinishedSessionContent(state: state)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .accessibilityElement(children: .contain)
    }

    private var currentMatchups: some View {
        MatchupList(matchups: state.matchups)
    }
}

private struct RoundHeading: View {
    let state: GweiloSessionActivityAttributes.ContentState
    var compact = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("Runda \(state.currentRound)")
                .font(.custom("AvenirNextCondensed-Bold", size: compact ? 15 : 16, relativeTo: .subheadline))
                .foregroundStyle(LiveActivityStyle.text)

            Text("od \(state.totalRounds)")
                .font(.caption.weight(.medium))
                .foregroundStyle(LiveActivityStyle.secondaryText)
        }
        .lineLimit(1)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SessionSignature: View {
    let isLive: Bool

    var body: some View {
        HStack(spacing: 5) {
            if isLive {
                Circle()
                    .fill(LiveActivityStyle.live)
                    .frame(width: 6, height: 6)
            }

            Text("Gweilo")
                .font(.custom("AvenirNextCondensed-Bold", size: 15, relativeTo: .subheadline))
                .foregroundStyle(LiveActivityStyle.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isLive ? "Gweilo termin uživo" : "Gweilo")
    }
}

private struct MatchupList: View {
    let matchups: [GweiloSessionActivityAttributes.Matchup]

    var body: some View {
        if matchups.isEmpty {
            Text("Nema aktivnog meča")
                .font(.subheadline)
                .foregroundStyle(LiveActivityStyle.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ViewThatFits(in: .vertical) {
                rows(limit: 3)
                rows(limit: 2)
                rows(limit: 1)
            }
        }
    }

    private func rows(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(matchups.prefix(limit).indices, id: \.self) { index in
                let matchup = matchups[index]
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(matchup.left)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("vs")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(LiveActivityStyle.secondaryText)
                        .fixedSize()
                    Text(matchup.right)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(LiveActivityStyle.text)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(matchup.left) protiv \(matchup.right), \(matchup.kind)")
            }

            if matchups.count > limit {
                Text("Još \(matchups.count - limit)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(LiveActivityStyle.secondaryText)
                    .accessibilityLabel("Broj dodatnih mečeva: \(matchups.count - limit)")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NextRoundFooter: View {
    let matchups: [GweiloSessionActivityAttributes.Matchup]

    var body: some View {
        if let first = matchups.first {
            HStack(spacing: 7) {
                Text("Sledeći:")
                    .fontWeight(.semibold)
                Text("\(first.left) vs \(first.right)")
                    .lineLimit(1)

                if matchups.count > 1 {
                    Text("+\(matchups.count - 1)")
                        .monospacedDigit()
                        .fixedSize()
                }
            }
            .font(.caption)
            .foregroundStyle(LiveActivityStyle.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 5)
            .overlay(alignment: .top) {
                Rectangle().fill(LiveActivityStyle.fill).frame(height: 1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sledeća runda: " + matchups.map { "\($0.left) protiv \($0.right)" }.joined(separator: ", "))
        }
    }
}

private struct FinishedSessionContent: View {
    let state: GweiloSessionActivityAttributes.ContentState
    var compact = false

    private var isCancelled: Bool {
        state.status == "cancelled"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 10) {
            HStack(spacing: 9) {
                Image(
                    systemName: isCancelled
                        ? "xmark.circle.fill"
                        : "checkmark.circle.fill"
                )
                .font(.title3)
                .foregroundStyle(
                    isCancelled
                        ? LiveActivityStyle.secondaryText
                        : LiveActivityStyle.live
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(state.headline)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(LiveActivityStyle.text)

                    if let latestResult = state.latestResult {
                        Text(latestResult)
                            .font(.caption)
                            .foregroundStyle(LiveActivityStyle.secondaryText)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if !compact {
                    SessionSignature(isLive: false)
                }
            }

            if !isCancelled {
                PerformanceSummary(state: state)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct PerformanceSummary: View {
    let state: GweiloSessionActivityAttributes.ContentState

    var body: some View {
        if
            let bestName = state.bestPlayerName,
            let bestDelta = state.bestPlayerDelta,
            let worstName = state.worstPlayerName,
            let worstDelta = state.worstPlayerDelta
        {
            HStack(spacing: 12) {
                PerformanceValue(
                    name: bestName,
                    delta: bestDelta,
                    systemImage: "arrow.up.right"
                )

                Divider()
                    .overlay(LiveActivityStyle.fill)

                PerformanceValue(
                    name: worstName,
                    delta: worstDelta,
                    systemImage: "arrow.down.right"
                )
            }
            .frame(height: 32)
        }
    }
}

private struct PerformanceValue: View {
    let name: String
    let delta: Int
    let systemImage: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.bold))
                .foregroundStyle(
                    delta >= 0 ? LiveActivityStyle.live : .red.opacity(0.82)
                )

            Text(name)
                .lineLimit(1)

            Spacer(minLength: 2)

            Text(delta > 0 ? "+\(delta)" : "\(delta)")
                .monospacedDigit()
                .foregroundStyle(
                    delta >= 0 ? LiveActivityStyle.live : .red.opacity(0.82)
                )
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(LiveActivityStyle.text)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct CompactLiveMark: View {
    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(LiveActivityStyle.live)
                .frame(width: 6, height: 6)
            Text("G")
                .font(.caption2.weight(.bold))
                .foregroundStyle(LiveActivityStyle.text)
        }
        .accessibilityLabel("Gweilo termin uživo")
    }
}

private struct MinimalLiveMark: View {
    var body: some View {
        Circle()
            .fill(LiveActivityStyle.live)
            .frame(width: 10, height: 10)
            .overlay {
                Circle().stroke(LiveActivityStyle.accent, lineWidth: 2)
                    .padding(-3)
            }
            .accessibilityLabel("Gweilo termin uživo")
    }
}

#if DEBUG
#Preview(
    "Lock Screen",
    as: .content,
    using: GweiloSessionActivityAttributes.preview,
    widget: { GweiloSessionLiveActivity() },
    contentStates: {
        GweiloSessionActivityAttributes.ContentState.previewActive
        GweiloSessionActivityAttributes.ContentState.previewCompleted
    }
)

#Preview(
    "Dynamic Island – Expanded · Active + Completed",
    as: .dynamicIsland(.expanded),
    using: GweiloSessionActivityAttributes.preview,
    widget: { GweiloSessionLiveActivity() },
    contentStates: {
        GweiloSessionActivityAttributes.ContentState.previewActive
        GweiloSessionActivityAttributes.ContentState.previewCompleted
    }
)

#Preview(
    "Dynamic Island – Compact",
    as: .dynamicIsland(.compact),
    using: GweiloSessionActivityAttributes.preview,
    widget: { GweiloSessionLiveActivity() },
    contentStates: {
        GweiloSessionActivityAttributes.ContentState.previewActive
    }
)

#Preview(
    "Dynamic Island – Minimal",
    as: .dynamicIsland(.minimal),
    using: GweiloSessionActivityAttributes.preview,
    widget: { GweiloSessionLiveActivity() },
    contentStates: {
        GweiloSessionActivityAttributes.ContentState.previewActive
    }
)
#endif
