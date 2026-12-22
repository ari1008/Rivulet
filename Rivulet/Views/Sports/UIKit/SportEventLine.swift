// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import UIKit

/// One line of a match's page: a goal, a figure, a team's periods, a place in a race, a channel.
struct SportEventLine {
    struct Mark {
        let symbol: String
        let tint: UIColor
        let label: String
    }

    var leading = ""
    var middle = ""
    var trailing = ""
    /// Beside the leading text, or beside the trailing one when there is no leading text.
    var mark: Mark?
}

struct SportEventSection {
    let title: String
    let lines: [SportEventLine]
}

extension SportEventSection {
    /// What may be told of an event. `event` is the one the viewer may see; a hidden result leaves the recap out too.
    static func sections(for event: SportEvent, recap: EventRecap, broadcasts: [Broadcast], hidesScore: Bool) -> [Self] {
        let told = hidesScore ? EventRecap() : recap
        return [
            Self(title: String(localized: "Where to Watch"), lines: event.state == .finished ? [] : broadcasts.map(line)),
            Self(title: String(localized: "Key Moments"), lines: told.moments.map { line($0, in: event) }),
            Self(title: String(localized: "By Period"), lines: periods(of: event)),
            Self(title: String(localized: "Statistics"), lines: told.figures.map {
                SportEventLine(leading: $0.home, middle: $0.kind.title, trailing: $0.away)
            }),
            Self(title: String(localized: "Classification"), lines: event.isRace ? event.sides.enumerated().map { place, side in
                SportEventLine(leading: "\(place + 1)   \(side.team.name)")
            } : []),
        ].filter { !$0.lines.isEmpty }
    }

    private static func line(_ broadcast: Broadcast) -> SportEventLine {
        SportEventLine(leading: ChannelName.title(of: broadcast.channel.name), trailing: broadcast.program.timeRange)
    }

    private static func line(_ moment: EventRecap.Moment, in event: SportEvent) -> SportEventLine {
        let mark: SportEventLine.Mark = switch moment.kind {
        case .score: .init(symbol: event.competition?.sport.systemImage ?? "circle.fill", tint: .white, label: String(localized: "Goal"))
        case .redCard: .init(symbol: "rectangle.portrait.fill", tint: .systemRed, label: String(localized: "Red card"))
        }
        let text = [moment.clock, moment.player].compactMap(\.self).joined(separator: "  ")
        return moment.isHome ? SportEventLine(leading: text, mark: mark) : SportEventLine(trailing: text, mark: mark)
    }

    private static func periods(of event: SportEvent) -> [SportEventLine] {
        guard let home = event.home, let away = event.away, home.periods.count > 1, event.state != .scheduled else { return [] }
        return [home, away].map { side in
            // Sets won are not the sum of a tennis player's games.
            let total = event.competition?.sport == .tennis ? nil : side.score
            let periods = side.periods.map(padded).joined(separator: "  ")
            return SportEventLine(leading: side.team.shortName,
                                  trailing: [periods, total.map(padded)].compactMap(\.self).joined(separator: "     "))
        }
    }

    /// Figure spaces keep the columns of both teams in line.
    private static func padded(_ score: String) -> String {
        String(repeating: "\u{2007}", count: max(0, 3 - score.count)) + score
    }
}

final class SportEventLineCell: UITableViewCell {
    static let reuseID = "SportEventLineCell"
    static let height: CGFloat = 62

    private let plate = UIView()
    private let leading = UILabel()
    private let middle = UILabel()
    private let trailing = UILabel()
    private let leadingMark = UIImageView()
    private let trailingMark = UIImageView()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundConfiguration = .clear()
        focusStyle = .custom
        selectionStyle = .none
        plate.layer.cornerRadius = 14
        plate.layer.cornerCurve = .continuous
        plate.frame = contentView.bounds
        plate.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentView.addSubview(plate)
        for label in [leading, middle, trailing] {
            label.font = .monospacedDigitSystemFont(ofSize: 27, weight: .medium)
            label.textColor = .white
        }
        middle.textColor = UIColor.white.withAlphaComponent(0.65)
        for mark in [leadingMark, trailingMark] {
            mark.preferredSymbolConfiguration = .init(pointSize: 22, weight: .semibold)
            mark.setContentHuggingPriority(.required, for: .horizontal)
        }
        let sides = UIStackView(arrangedSubviews: [leadingMark, leading, UIView(), trailing, trailingMark])
        sides.spacing = 14
        sides.alignment = .center
        for part in [sides, middle] {
            part.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(part)
            part.centerYAnchor.constraint(equalTo: contentView.centerYAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            sides.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24),
            sides.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24),
            middle.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ line: SportEventLine) {
        (leading.text, middle.text, trailing.text) = (line.leading, line.middle, line.trailing)
        let isLeading = !line.leading.isEmpty
        for (view, isUsed) in [(leadingMark, isLeading), (trailingMark, !isLeading)] {
            view.image = isUsed ? line.mark.flatMap { UIImage(systemName: $0.symbol) } : nil
            view.tintColor = line.mark?.tint
            view.isHidden = view.image == nil
        }
        accessibilityLabel = [line.mark?.label ?? "", line.leading, line.middle, line.trailing]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// Nothing to press: focus is there to read on, and only a faint plate tells where it is.
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let isFocused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations {
            self.plate.backgroundColor = UIColor.white.withAlphaComponent(isFocused ? 0.16 : 0)
        }
    }
}
