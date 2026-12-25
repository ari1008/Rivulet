// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// The words Home opens with.
nonisolated enum DayGreeting {
    static func text(name: String?, at date: Date = Date(), calendar: Calendar = .current) -> String {
        let name = name.flatMap { $0.isEmpty ? nil : $0 }
        // Evening starts when French says "bonsoir", and the small hours still belong to it.
        if (5..<18).contains(calendar.component(.hour, from: date)) {
            return name.map { String(localized: "Hello \($0)") } ?? String(localized: "Hello")
        }
        return name.map { String(localized: "Good Evening \($0)") } ?? String(localized: "Good Evening")
    }
}
