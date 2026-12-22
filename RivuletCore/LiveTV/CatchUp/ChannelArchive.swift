// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// How far back a channel can be replayed, and how its provider names a moment of the past.
nonisolated struct ChannelArchive: Hashable, Codable, Sendable {
    enum Style: Hashable, Codable, Sendable {
        /// `/timeshift/user/pass/<minutes>/<start>/<id>.ts`, the start in the panel's own time zone.
        case xtream(timeZone: String?)
        /// A full address with the start and end to fill in.
        case template(String)
        /// The same, added to the live address.
        case append(String)
    }

    let days: Int
    let style: Style

    /// Reads a playlist's `catchup`, `catchup-days` and `catchup-source`.
    init?(catchup: String?, days: String?, source: String?) {
        let days = days.flatMap(Int.init) ?? 1
        guard let catchup = catchup?.lowercased(), days > 0 else { return nil }
        switch catchup {
        case "default": guard let source else { return nil }; self.init(days: days, style: .template(source))
        case "append": guard let source else { return nil }; self.init(days: days, style: .append(source))
        case "shift", "timeshift": self.init(days: days, style: .append("?utc={utc}&lutc={lutc}"))
        case "xc": self.init(days: days, style: .xtream(timeZone: nil))
        default: return nil
        }
    }

    init(days: Int, style: Style) {
        self.days = days
        self.style = style
    }

    func covers(_ start: Date, now: Date = Date()) -> Bool {
        start < now && now.timeIntervalSince(start) < TimeInterval(days) * 86_400
    }

    /// The address that plays `live` from `start` to `end`.
    func url(live: URL, from start: Date, to end: Date, now: Date = Date()) -> URL? {
        switch style {
        case .xtream(let zone): Self.xtreamURL(live: live, from: start, to: end, zone: zone.flatMap(TimeZone.init(identifier:)))
        case .template(let source): URL(string: Self.filled(source, start, end, now))
        case .append(let suffix):
            URL(string: live.absoluteString + Self.filled(
                live.query() != nil && suffix.hasPrefix("?") ? "&" + suffix.dropFirst() : suffix, start, end, now))
        }
    }

    /// The live address is `<server>/live/<user>/<pass>/<id>.<ext>`; playlists often leave "live" out.
    private static func xtreamURL(live: URL, from start: Date, to end: Date, zone: TimeZone?) -> URL? {
        guard var components = URLComponents(url: live, resolvingAgainstBaseURL: false) else { return nil }
        var path = components.percentEncodedPath.split(separator: "/").map(String.init)
        guard path.count >= 3, let file = path.popLast(), let password = path.popLast(), let user = path.popLast() else { return nil }
        if path.last == "live" { path.removeLast() }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone ?? .gmt
        formatter.dateFormat = "yyyy-MM-dd:HH-mm"
        let minutes = Int((end.timeIntervalSince(start) / 60).rounded(.up))
        path += ["timeshift", user, password, String(minutes), formatter.string(from: start), file]
        components.percentEncodedPath = "/" + path.joined(separator: "/")
        return components.url
    }

    /// Players agree on these names, with or without a "$" before the brace.
    private static func filled(_ template: String, _ start: Date, _ end: Date, _ now: Date) -> String {
        func seconds(_ date: Date) -> String { String(Int(date.timeIntervalSince1970)) }
        let duration = String(Int(end.timeIntervalSince(start)))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: start)
        func padded(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        let values = [
            "utc": seconds(start), "start": seconds(start), "utcend": seconds(end), "end": seconds(end),
            "lutc": seconds(now), "now": seconds(now), "timestamp": seconds(now), "duration": duration,
            "offset": String(Int(now.timeIntervalSince(start))),
            "Y": padded(parts.year), "m": padded(parts.month), "d": padded(parts.day),
            "H": padded(parts.hour), "M": padded(parts.minute), "S": padded(parts.second),
        ]
        return values.reduce(template) { text, value in
            text.replacingOccurrences(of: "${\(value.key)}", with: value.value).replacingOccurrences(of: "{\(value.key)}", with: value.value)
        }
    }
}
