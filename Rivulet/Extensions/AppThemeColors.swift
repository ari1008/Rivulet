// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI
import UIKit

/// `AppTheme` for the UIKit pages, which do not import SwiftUI.
nonisolated enum AppColors {
    static let background = UIColor(AppTheme.background)
    static let surface = UIColor(AppTheme.surface)
    static let raisedSurface = UIColor(AppTheme.raisedSurface)
    static let text = UIColor(AppTheme.text)
    static let secondaryText = UIColor(AppTheme.secondaryText)
    static let prominent = UIColor(AppTheme.prominent)
    static let onProminent = UIColor(AppTheme.onProminent)
    static let progress = UIColor(AppTheme.progress)
    static let progressTrack = UIColor(AppTheme.progressTrack)
    static let live = UIColor(AppTheme.live)
}
