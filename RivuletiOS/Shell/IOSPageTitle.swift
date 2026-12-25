// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

extension EnvironmentValues {
    /// The view is one part of a page that has its own title, such as My Space.
    @Entry var isPagePart = false
}

extension View {
    /// The page's title in the bar, which it leaves alone when shown as a part of another page.
    func pageTitle(_ title: String, display: ToolbarTitleDisplayMode = .large) -> some View {
        modifier(IOSPageTitle(title: title, display: display))
    }
}

private struct IOSPageTitle: ViewModifier {
    let title: String
    let display: ToolbarTitleDisplayMode
    @Environment(\.isPagePart) private var isPagePart

    func body(content: Content) -> some View {
        if isPagePart {
            content
        } else {
            content.navigationTitle(title).toolbarTitleDisplayMode(display)
        }
    }
}
