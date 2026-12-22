// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI
import UniformTypeIdentifiers

/// Account > Tracking: the services what you watch goes to, the question at the end, and the file for Letterboxd.
struct IOSTrackingView: View {
    @Bindable private var hub = TrackingHub.shared

    var body: some View {
        Form {
            Section {
                ForEach(TrackingService.allCases) { service in
                    NavigationLink {
                        IOSTrackingServiceView(service: service)
                    } label: {
                        LabeledContent(service.name) {
                            if hub.needsSignIn(service) {
                                Text("Sign In Again").foregroundStyle(.orange)
                            } else if hub.isConnected(service) {
                                Text("Connected")
                            }
                        }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What you watch, your stars and your likes go to every connected service.")
                    // Trakt's terms ask for this sentence.
                    Text("Rivulet uses Trakt but is not endorsed or certified by Trakt.")
                }
            }
            Section {
                Toggle("Ask for Stars at the End", isOn: $hub.asksForRating)
            } footer: {
                Text("After a movie, or a show's last episode.")
            }
            Section {
                if hub.watchedMovies.isEmpty {
                    Text("No movies watched yet").foregroundStyle(.secondary)
                } else {
                    ShareLink(item: LetterboxdFile(csv: letterboxdCSV), preview: SharePreview("Letterboxd.csv")) {
                        Label("Export Movies", systemImage: "square.and.arrow.up")
                    }
                }
                Link("Open Letterboxd Import", destination: URL(string: "https://letterboxd.com/import/")!)
            } header: {
                Text(verbatim: "Letterboxd")
            } footer: {
                Text("Letterboxd doesn't let personal apps connect. Export the movies you finished here with your stars, then import the file.")
            }
        }
        .navigationTitle("Tracking")
    }

    private var letterboxdCSV: String {
        LetterboxdExport.csv(hub.watchedMovies) { hub.opinion(of: $0).score }
    }
}

private struct LetterboxdFile: Transferable {
    let csv: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { Data($0.csv.utf8) }
            .suggestedFileName("Letterboxd.csv")
    }
}

/// Connects one service: the client ID of the person's own app registration, then a code approved on its site.
private struct IOSTrackingServiceView: View {
    let service: TrackingService
    private let hub = TrackingHub.shared
    @Environment(\.openURL) private var openURL
    @State private var clientID = ""
    @State private var code: TrackingDeviceCode?
    @State private var connecting: Task<Void, Never>?
    @State private var failure: String?

    var body: some View {
        Form {
            if hub.isConnected(service), !hub.needsSignIn(service) {
                Section {
                    LabeledContent("Status", value: String(localized: "Connected"))
                    Button("Disconnect", role: .destructive) { hub.disconnect(service) }
                } footer: {
                    if !service.hasLikes { Text("\(service.name) has stars but no likes.") }
                }
            } else if let code {
                Section {
                    LabeledContent("Code") {
                        Text(verbatim: code.userCode).font(.title2.monospaced().bold()).textSelection(.enabled)
                    }
                    Button("Open \(service.name)") { openURL(code.page) }
                    Button("Cancel", role: .cancel, action: cancel)
                } footer: {
                    Label { Text("Waiting for you to approve on \(service.name)…") } icon: { ProgressView() }
                }
            } else {
                Section {
                    IOSFormField("Client ID", text: $clientID, prompt: "Required")
                    Button("Connect", action: connect)
                        .disabled(trimmedID.isEmpty || connecting != nil)
                } footer: {
                    Text("Create an app on \(service.name)'s site, then paste its client ID here. It isn't a password.")
                }
                Section {
                    Link("Create an App on \(service.name)", destination: service.registrationURL)
                }
            }
        }
        .navigationTitle(service.name)
        .onDisappear(perform: cancel)
        .alert("Couldn't Connect", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
    }

    private var trimmedID: String { clientID.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func connect() {
        let client = hub.client(service, id: trimmedID)
        connecting = Task {
            do {
                let code = try await client.deviceCode()
                self.code = code
                let tokens = try await client.tokens(for: code)
                try hub.connect(service, clientID: client.clientID, tokens: tokens)
            } catch {
                if Task.isCancelled || isCancellationError(error) { return }
                failure = error.localizedDescription
            }
            code = nil
            connecting = nil
        }
    }

    private func cancel() {
        connecting?.cancel()
        connecting = nil
        code = nil
    }
}
