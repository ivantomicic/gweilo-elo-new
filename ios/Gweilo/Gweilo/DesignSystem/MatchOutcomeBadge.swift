import SwiftUI

extension MatchOutcome {
    var color: Color {
        switch self {
        case .win:
            GweiloTheme.lime
        case .loss:
            GweiloTheme.coral
        case .draw:
            GweiloTheme.amber
        }
    }

    fileprivate var assetName: String {
        switch self {
        case .win:
            "MatchResultWin"
        case .loss:
            "MatchResultLoss"
        case .draw:
            "MatchResultDraw"
        }
    }
}

struct MatchOutcomeBadge: View {
    let outcome: MatchOutcome

    @ScaledMetric(relativeTo: .caption) private var size = 38.0

    var body: some View {
        MatchOutcomeArtwork(outcome: outcome, size: size)
    }
}

struct MatchOutcomeArtwork: View {
    let outcome: MatchOutcome
    let size: CGFloat

    var body: some View {
        Image(outcome.assetName)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.18))
            .accessibilityLabel(outcome.label)
    }
}

struct MatchRecordColumnHeaders: View {
    var showsMatches = true
    @ScaledMetric(relativeTo: .caption) private var columnWidth = 48.0
    @ScaledMetric(relativeTo: .caption) private var drawsColumnWidth = 64.0

    var body: some View {
        HStack(spacing: 8) {
            if showsMatches {
                Text("MEČEVI")
                    .frame(width: columnWidth)
                    .accessibilityLabel("Mečevi")
            }
            Text("POBEDE")
                .frame(width: columnWidth)
                .accessibilityLabel("Pobede")
            Text("NEREŠENO")
                .frame(width: drawsColumnWidth)
                .accessibilityLabel("Nerešeno")
            Text("PORAZI")
                .frame(width: columnWidth)
                .accessibilityLabel("Porazi")
        }
        .lineLimit(1)
    }
}

struct MatchRecordColumns: View {
    @ScaledMetric(relativeTo: .caption) private var columnWidth = 48.0
    @ScaledMetric(relativeTo: .caption) private var drawsColumnWidth = 64.0

    let matches: Int
    let wins: Int
    let draws: Int
    let losses: Int
    var showsMatches = true

    var body: some View {
        HStack(spacing: 8) {
            if showsMatches {
                Text("\(matches)")
                    .foregroundStyle(.secondary)
                    .frame(width: columnWidth)
            }
            Text("\(wins)")
                .foregroundStyle(GweiloTheme.lime)
                .frame(width: columnWidth)
            Text("\(draws)")
                .foregroundStyle(GweiloTheme.amber)
                .frame(width: drawsColumnWidth)
            Text("\(losses)")
                .foregroundStyle(GweiloTheme.coral)
                .frame(width: columnWidth)
        }
        .font(.subheadline.monospacedDigit().weight(.medium))
        .lineLimit(1)
    }
}
