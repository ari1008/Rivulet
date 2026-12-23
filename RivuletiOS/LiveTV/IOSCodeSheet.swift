// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// Asks for a lock's code, or for a new one typed twice.
struct IOSCodeSheet: View {
    let title: String
    /// Said under a new code. Nil asks for the code there is.
    var newCodeNote: String?
    /// Nil when the code did it, else what to say.
    let submit: (String) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var repeated = ""
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    private var isOpening: Bool { newCodeNote == nil }
    private var canConfirm: Bool { LockCode.isValid(code) && (isOpening || code == repeated) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    field("Code", text: $code).focused($isTyping)
                    if !isOpening { field("Repeat the Code", text: $repeated) }
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem).foregroundStyle(.red) }
                        if let newCodeNote { Text(newCodeNote) }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isOpening ? "Open" : "Save", action: confirm).disabled(!canConfirm)
                }
            }
            .onAppear { isTyping = true }
        }
        .presentationDetents([.medium])
    }

    private func field(_ title: LocalizedStringKey, text: Binding<String>) -> some View {
        SecureField(title, text: text)
            .keyboardType(.numberPad)
            // Not a password to offer to the password manager.
            .textContentType(.oneTimeCode)
            .onChange(of: text.wrappedValue) { problem = nil }
    }

    private func confirm() {
        guard let text = submit(code) else { return dismiss() }
        code = ""
        repeated = ""
        // After the fields' own change, which clears it.
        Task { problem = text }
    }
}

extension String {
    static var notSaved: String { String(localized: "The code couldn't be saved.") }
}

extension LockCode.Attempt {
    var problem: String? {
        switch self {
        case .opened: nil
        case .wrongCode: String(localized: "Wrong code.")
        case .tooSoon(let date): String(localized: "Too many wrong codes. Try again at \(date.formatted(date: .omitted, time: .standard)).")
        }
    }
}
