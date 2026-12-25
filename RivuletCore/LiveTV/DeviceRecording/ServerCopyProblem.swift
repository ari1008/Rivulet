// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Why a recording couldn't be copied from the server that made it.
nonisolated enum ServerCopyProblem: LocalizedError {
    case refused(Int)
    case gone

    var errorDescription: String? {
        switch self {
        case .refused(let status): String(localized: "Dispatcharr refused the download (error \(status)).")
        case .gone: String(localized: "Dispatcharr no longer has this recording.")
        }
    }

    /// An error page also arrives as a finished file.
    static func check(_ file: URL, status: Int) throws {
        switch status {
        case 200..<300: break
        case 401: throw DispatcharrDVRError.keyRefused
        case 404: throw gone
        case 502...504: throw DispatcharrDVRError.unreachable
        default: throw refused(status)
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        // Without its file, the server sends to the list of pieces it recorded.
        guard MatroskaHeader.isRecognized(try handle.read(upToCount: 4) ?? Data()) else { throw gone }
    }

    static func text(of error: any Error) -> String {
        switch (error as? URLError)?.code {
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .timedOut:
            DispatcharrDVRError.unreachable.localizedDescription
        default: error.localizedDescription
        }
    }
}
