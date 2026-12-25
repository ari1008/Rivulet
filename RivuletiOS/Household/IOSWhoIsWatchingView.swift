// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// The people at home, each a tap away, or a code.
struct IOSWhoIsWatchingView: View {
    let canCancel: Bool
    /// Someone entered, or whoever was here stays.
    let done: () -> Void
    @ObservedObject private var store = ViewerStore.shared
    @State private var asking: Viewer?
    @State private var entering: String?
    /// Said under the code, or over the people when nobody was asked for one.
    @State private var problem: String?
    @State private var recovering = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let asking, let holder = store.codeHolder(for: asking) {
                IOSCodePad(viewer: holder, problem: problem, isChecking: entering != nil,
                           submit: { enter(asking, code: $0) }, forgot: holder.isFirst && store.recoveryAccount != nil ? { recovering = true } : nil) {
                    self.asking = nil
                    problem = nil
                }
                .transition(.opacity)
            } else {
                people.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: asking)
        .sheet(isPresented: $recovering) {
            IOSForgottenCodeView {
                recovering = false
                asking = nil
                problem = nil
            }
        }
    }

    private var people: some View {
        ScrollView {
            VStack(spacing: 36) {
                Text("Who’s Watching?").font(.largeTitle.bold()).multilineTextAlignment(.center)
                if let problem {
                    Text(verbatim: problem).font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                }
                // A grid starts at the left, so a few people get a centered row.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        ForEach(store.viewers) { person($0).frame(width: 140) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 24)], spacing: 28) {
                        ForEach(store.viewers) { person($0) }
                    }
                }
                if canCancel { Button("Cancel", action: done) }
            }
            .padding(24)
            .containerRelativeFrame(.vertical, alignment: .center) { length, _ in length }
        }
        .scrollBounceBehavior(.basedOnSize)
        .disabled(entering != nil)
    }

    private func person(_ viewer: Viewer) -> some View {
        Button { choose(viewer) } label: {
            VStack(spacing: 12) {
                IOSViewerBadge(viewer: viewer, size: 104)
                    .overlay { if entering == viewer.id { ProgressView().controlSize(.large) } }
                    .opacity(entering == viewer.id ? 0.5 : 1)
                HStack(spacing: 5) {
                    Text(verbatim: viewer.name).lineLimit(1)
                    if store.codeHolder(for: viewer) != nil { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                }
                .font(.headline)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel(viewer.name)
        .accessibilityHint(store.codeHolder(for: viewer) == nil ? "" : String(localized: "Asks for a code"))
        .accessibilityIdentifier("viewer-\(viewer.name)")
    }

    private func choose(_ viewer: Viewer) {
        problem = nil
        // Whoever opened this is already in.
        if canCancel, viewer.id == store.activeID { return done() }
        if store.codeHolder(for: viewer) == nil { enter(viewer) } else { asking = viewer }
    }

    private func enter(_ viewer: Viewer, code: String? = nil) {
        entering = viewer.id
        problem = nil
        Task {
            let entry = await store.enter(viewer, code: code)
            entering = nil
            switch entry {
            case .entered: done()
            case .refused(let attempt): problem = attempt.problem
            case .failed(let message):
                asking = nil
                problem = message
            }
        }
    }
}

/// A person's code, typed on the pad or a keyboard. The last digit confirms.
private struct IOSCodePad: View {
    let viewer: Viewer
    let problem: String?
    let isChecking: Bool
    let submit: (String) -> Void
    var forgot: (() -> Void)?
    let cancel: () -> Void
    @State private var digits = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                IOSViewerBadge(viewer: viewer, size: 72)
                Text("\(viewer.name)'s code").font(.title2.bold())
                HStack(spacing: 18) {
                    ForEach(0..<ViewerCode.length, id: \.self) { place in
                        Circle().strokeBorder(.white, lineWidth: 1.5)
                            .background(Circle().fill(place < digits.count ? .white : .clear))
                            .frame(width: 14, height: 14)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("\(digits.count) of \(ViewerCode.length) digits")
                Text(verbatim: problem ?? " ").font(.callout).foregroundStyle(.red).multilineTextAlignment(.center)
                Grid(horizontalSpacing: 22, verticalSpacing: 14) {
                    ForEach([[1, 2, 3], [4, 5, 6], [7, 8, 9]], id: \.self) { row in
                        GridRow { ForEach(row, id: \.self) { key($0) } }
                    }
                    GridRow {
                        Button("Cancel", action: cancel).font(.callout)
                        key(0)
                        Button("Delete", systemImage: "delete.left") { digits = String(digits.dropLast()) }
                            .labelStyle(.iconOnly).font(.title2).disabled(digits.isEmpty)
                    }
                }
                .disabled(isChecking)
                if let forgot { Button("Forgot the Code?", action: forgot).font(.callout) }
            }
            .padding(24)
            .containerRelativeFrame(.vertical, alignment: .center) { length, _ in length }
        }
        .scrollBounceBehavior(.basedOnSize)
        .sensoryFeedback(.error, trigger: problem) { $1 != nil }
        .focusable()
        .focusEffectDisabled()
        .focused($isTyping)
        .onAppear { isTyping = true }
        .onKeyPress(characters: .decimalDigits) { press in
            press.characters.compactMap(\.wholeNumberValue).forEach(type)
            return .handled
        }
        .onKeyPress(.delete) {
            digits = String(digits.dropLast())
            return .handled
        }
        .onKeyPress(.escape) {
            cancel()
            return .handled
        }
    }

    private func key(_ digit: Int) -> some View {
        Button { type(digit) } label: {
            Text(digit, format: .number).font(.title).frame(width: 72, height: 72).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityIdentifier("code-\(digit)")
    }

    private func type(_ digit: Int) {
        guard !isChecking, digits.count < ViewerCode.length else { return }
        digits += String(digit)
        guard digits.count == ViewerCode.length else { return }
        let code = digits
        digits = ""
        submit(code)
    }
}

/// The first person's way back in without their code: the password of their account on the server.
private struct IOSForgottenCodeView: View {
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var isChecking = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let account = ViewerStore.shared.recoveryAccount {
                    Section {
                        LabeledContent("User") { Text(verbatim: account.userName) }
                        IOSFormField("Password", text: $password, prompt: "Required", kind: .password)
                    } footer: {
                        VStack(alignment: .leading, spacing: 8) {
                            if let problem { Text(verbatim: problem).foregroundStyle(.red) }
                            Text("Your \(account.kind.displayName) password removes the code. You can then choose a new one under Account, People.")
                        }
                    }
                }
            }
            .navigationTitle("Forgotten Code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Remove Code", action: check).disabled(password.isEmpty || isChecking)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func check() {
        guard let kind = ViewerStore.shared.recoveryAccount?.kind else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            do {
                try await ViewerStore.shared.forgetFirstCode(password: password)
                done()
            } catch {
                problem = OtherServerKind.entry(for: kind)?.failureMessage(error)
            }
        }
    }
}
