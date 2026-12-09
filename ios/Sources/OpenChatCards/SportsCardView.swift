import Foundation
import SwiftUI
import OpenChatUI

/// Scoreboard, schedule, or standings.
public struct SportsCardView: View {
    public let payload: SportsPayload
    public let context: any CapabilityViewContext

    @Environment(\.chatTheme) private var theme

    public init(payload: SportsPayload, context: any CapabilityViewContext) {
        self.payload = payload
        self.context = context
    }

    public var body: some View {
        CapabilityCard {
            VStack(alignment: .leading, spacing: 12) {
                CapabilityCardHeader(systemImage: "sportscourt", title: payload.title ?? payload.league, subtitle: payload.title == nil ? nil : payload.league)
                switch payload.kind {
                case .scoreboard:
                    rows(payload.games) { scoreRow($0) }
                case .schedule:
                    rows(payload.games) { scheduleRow($0) }
                case .standings:
                    standings
                }
            }
        }
    }

    private func rows<Content: View>(_ games: [SportsPayload.Game], @ViewBuilder row: @escaping (SportsPayload.Game) -> Content) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                if index > 0 { CardHairline() }
                row(game)
                    .padding(.vertical, 10)
            }
        }
    }

    // MARK: Scoreboard

    private func scoreRow(_ game: SportsPayload.Game) -> some View {
        let winner = SportsText.winner(game)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                teamLine(game.away, score: game.awayScore, isWinner: winner == .away, isLoser: winner == .home)
                teamLine(game.home, score: game.homeScore, isWinner: winner == .home, isLoser: winner == .away)
            }
            statusText(game)
                .frame(width: 104, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func teamLine(_ team: SportsPayload.Team, score: Int?, isWinner: Bool, isLoser: Bool) -> some View {
        HStack(spacing: 8) {
            if team.logoURL != nil {
                CapabilityRemoteImage(url: team.logoURL, contentMode: .fit, placeholderSymbol: "shield")
                    .frame(width: 20, height: 20)
                    .clipShape(Circle())
                    .accessibilityHidden(true)
            }
            Text(SportsText.shortName(team))
                .font(theme.bodyFont(size: 15, weight: isWinner ? .bold : .semibold))
                .frame(width: 48, alignment: .leading)
                .accessibilityLabel(team.name)
            Text(team.name)
                .font(theme.captionFont)
                .foregroundStyle(theme.mutedTextColor)
                .lineLimit(1)
                .accessibilityHidden(true)
            Spacer(minLength: 4)
            if let score {
                Text("\(score)")
                    .font(theme.bodyFont(size: 17, weight: isWinner ? .bold : .medium).monospacedDigit())
            }
        }
        .foregroundStyle(isLoser ? theme.secondaryTextColor : theme.primaryTextColor)
    }

    @ViewBuilder
    private func statusText(_ game: SportsPayload.Game) -> some View {
        Group {
            if let status = SportsText.status(game) {
                Text(status)
            } else if let date = game.startDate {
                Text(date, format: .dateTime.weekday(.abbreviated).hour().minute())
            }
        }
        .font(theme.captionFont.weight(game.status == .live ? .semibold : .regular))
        .foregroundStyle(game.status == .live ? theme.accentColor : theme.secondaryTextColor)
        .multilineTextAlignment(.trailing)
        .lineLimit(2)
    }

    // MARK: Schedule

    private func scheduleRow(_ game: SportsPayload.Game) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(SportsText.matchup(game))
                    .font(theme.bodyFont(size: 15, weight: .semibold))
                    .foregroundStyle(theme.primaryTextColor)
                Text("\(game.away.name) at \(game.home.name)")
                    .font(theme.captionFont)
                    .foregroundStyle(theme.mutedTextColor)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let date = game.startDate, game.status == .scheduled {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    Text(date, format: .dateTime.hour().minute())
                }
                .font(theme.captionFont)
                .foregroundStyle(theme.secondaryTextColor)
            } else {
                statusText(game)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Standings

    private var showsTies: Bool {
        payload.standings.contains { $0.ties != nil }
    }

    private var standings: some View {
        VStack(spacing: 0) {
            standingsRow(rank: "#", team: "Team", wins: "W", losses: "L", ties: "T", isHeader: true)
                .padding(.bottom, 6)
            ForEach(payload.standings.sorted { $0.rank < $1.rank }) { standing in
                CardHairline()
                standingsRow(
                    rank: "\(standing.rank)",
                    team: standing.team.name,
                    wins: "\(standing.wins)",
                    losses: "\(standing.losses)",
                    ties: standing.ties.map { "\($0)" } ?? "0",
                    isHeader: false
                )
                .padding(.vertical, 9)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(standing.rank). \(standing.team.name), \(standing.wins) wins, \(standing.losses) losses")
            }
        }
    }

    private func standingsRow(rank: String, team: String, wins: String, losses: String, ties: String, isHeader: Bool) -> some View {
        HStack(spacing: 8) {
            Text(rank).frame(width: 24, alignment: .leading)
            Text(team).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
            Text(wins).frame(width: 32, alignment: .trailing)
            Text(losses).frame(width: 32, alignment: .trailing)
            if showsTies {
                Text(ties).frame(width: 32, alignment: .trailing)
            }
        }
        .font(isHeader ? theme.captionFont.weight(.semibold) : theme.bodyFont(size: 15).monospacedDigit())
        .foregroundStyle(isHeader ? theme.mutedTextColor : theme.primaryTextColor)
    }
}
