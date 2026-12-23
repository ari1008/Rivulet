// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// The films and series of the IPTV subscriptions, in a category of their own: the same library page as a
/// server's, with a switch between Movies and TV Shows.
struct IOSIPTVLibraryView: View {
    var showsAccount = false
    @ObservedObject private var iptv = IPTVLibraries.shared
    @ObservedObject private var viewers = ViewerStore.shared
    @ObservedObject private var adults = AdultLock.shared
    @State private var adultRequest: IOSAdultCodeRequest?
    @AppStorage("iosIPTVLibrary") private var pickedKey = ""

    private var library: MediaLibrary? {
        iptv.libraries.first { $0.settingKey == pickedKey } ?? iptv.libraries.first
    }

    var body: some View {
        page
            .toolbar {
                if adults.locksSomething {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Adult Content", systemImage: adults.isOpen ? "lock.open" : "lock") { IOSAdultLockButtons(request: $adultRequest) }
                    }
                }
            }
            .adultCodeSheet($adultRequest)
    }

    @ViewBuilder
    private var page: some View {
        if let library {
            IOSLibraryPage(library: library, showsAccount: showsAccount)
                // Its grid and rows are view state: another library, or another person's marks, or the adult lock's move, start afresh.
                .id("\(library.settingKey)|\(viewers.activeID)|\(adults.shield.hashValue)")
                .safeAreaBar(edge: .top) { if iptv.libraries.count > 1 { switcher(library) } }
        } else if iptv.isReading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ContentUnavailableView("No Items", systemImage: "film.stack")
        }
    }

    @ViewBuilder
    private func switcher(_ library: MediaLibrary) -> some View {
        let picker = Picker("Library", selection: Binding(get: { library.settingKey }, set: { pickedKey = $0 })) {
            ForEach(iptv.libraries, id: \.settingKey) { Text(verbatim: iptv.title(of: $0)).tag($0.settingKey) }
        }
        // Two fit side by side; the libraries of a second subscription do not.
        if iptv.libraries.count == 2 {
            picker.pickerStyle(.segmented).frame(maxWidth: 420).padding(.horizontal).padding(.bottom, 8)
        } else {
            picker.pickerStyle(.menu)
        }
    }
}
