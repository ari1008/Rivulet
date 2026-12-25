// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

nonisolated extension Result where Failure == any Error {
    /// What `work` answers, or why it failed, to send back from a task group with the id it belongs to. Awaiting inside
    /// the returned tuple instead loses the id in an optimized build (Swift 6.4.4): see `awaited_inside_a_returned_tuple`.
    init(_ work: () async throws -> Success) async {
        do { self = .success(try await work()) } catch { self = .failure(error) }
    }
}
