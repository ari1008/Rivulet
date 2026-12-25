// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// A download as it arrives. A big one goes to a file and comes back mapped from it, so the 100 MB of a guide or a film
/// list do not count against the app's memory. The file has no name from the start: nothing else can open it, and the
/// system takes it back with the last reader, or with the app.
nonisolated struct SpooledBody {
    private static let largestInMemory = 4 << 20

    private var held = Data()
    private var file: FileHandle?
    private(set) var count = 0

    mutating func append(_ chunk: Data) throws {
        count += chunk.count
        if file == nil, count > Self.largestInMemory, let opened = Self.namelessFile() {
            try opened.write(contentsOf: held)
            held = Data()
            file = opened
        }
        if let file { try file.write(contentsOf: chunk) } else { held.append(chunk) }
    }

    func data() throws -> Data {
        guard let file else { return held }
        guard let bytes = mmap(nil, count, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0), bytes != MAP_FAILED else {
            throw POSIXError(.ENOMEM)
        }
        return Data(bytesNoCopy: bytes, count: count, deallocator: .unmap)
    }

    /// Nil when it cannot be made: the body then stays in memory.
    private static func namelessFile() -> FileHandle? {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString).path(percentEncoded: false)
        let descriptor = open(path, O_RDWR | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return nil }
        unlink(path)
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}
