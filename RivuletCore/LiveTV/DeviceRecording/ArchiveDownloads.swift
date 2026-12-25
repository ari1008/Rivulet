// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import Foundation

/// Fetches programmes from channels' archives, and recordings from a server, into files named by recording id.
@MainActor
protocol ArchiveDownloading: AnyObject {
    var onEvent: (ArchiveDownloadEvent) -> Void { get set }
    /// Starts at `date` at the earliest; the system picks the moment.
    func start(_ request: URLRequest, id: String, notBefore date: Date)
    func cancel(id: String) async
    /// The downloads waiting or running, those of an earlier launch included.
    func activeIDs() async -> Set<String>
}

nonisolated enum ArchiveDownloadEvent: Equatable, Sendable {
    /// `total` is nil when the server doesn't say.
    case progress(id: String, bytes: Int64, total: Int64? = nil)
    case finished(id: String)
    case failed(id: String, problem: String)
}

/// The background session behind `ArchiveDownloads`: the system runs its transfers while the app is
/// suspended or closed, which a live recording cannot do. Nonisolated so the finished file is moved
/// inside the delegate callback, before the system deletes it.
nonisolated final class ArchiveDownloads: NSObject, ArchiveDownloading, URLSessionDownloadDelegate, @unchecked Sendable {
    static let sessionIdentifier = "com.gstudios.rivulet.recordings"
    /// Called once every queued event of a background launch is delivered. Set by the app.
    @MainActor static var backgroundEventsFinished: () -> Void = {}

    @MainActor var onEvent: (ArchiveDownloadEvent) -> Void = { _ in }

    private let directory: URL
    private var session: URLSession!
    /// Touched only on the serial delegate queue.
    private var lastProgress: [Int: Date] = [:]
    /// What was wrong with a file that did arrive.
    private var problems: [Int: String] = [:]

    init(directory: URL) {
        self.directory = directory
        super.init()
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        configuration.isDiscretionary = false
        configuration.sessionSendsLaunchEvents = true
        // One connection: many subscriptions allow no more.
        configuration.httpMaximumConnectionsPerHost = 1
        // A repeating recording waits up to a week before it starts.
        configuration.timeoutIntervalForResource = 14 * 86_400
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    @MainActor func start(_ request: URLRequest, id: String, notBefore date: Date) {
        let task = session.downloadTask(with: request)
        task.taskDescription = id
        task.earliestBeginDate = date
        task.resume()
    }

    @MainActor func cancel(id: String) async {
        for task in await session.allTasks where task.taskDescription == id { task.cancel() }
    }

    @MainActor func activeIDs() async -> Set<String> {
        Set(await session.allTasks.filter { $0.state == .running || $0.state == .suspended }.compactMap(\.taskDescription))
    }

    private func send(_ event: ArchiveDownloadEvent) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.onEvent(event) } }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let now = Date()
        guard let id = downloadTask.taskDescription,
              now.timeIntervalSince(lastProgress[downloadTask.taskIdentifier] ?? .distantPast) > 1 else { return }
        lastProgress[downloadTask.taskIdentifier] = now
        send(.progress(id: id, bytes: totalBytesWritten, total: totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription else { return }
        do {
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            if DeviceRecording.isServerCopy(id: id) {
                try ServerCopyProblem.check(location, status: status)
            } else {
                try Self.check(location, status: status)
            }
            let file = directory.appending(path: DeviceRecording.fileName(id: id))
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: file)
            try FileManager.default.moveItem(at: location, to: file)
            send(.finished(id: id))
        } catch {
            // Told once the task has ended: asking again before that would find it still running.
            problems[downloadTask.taskIdentifier] = error.localizedDescription
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lastProgress[task.taskIdentifier] = nil
        let found = problems.removeValue(forKey: task.taskIdentifier)
        guard let id = task.taskDescription,
              let problem = found ?? error.map({ DeviceRecording.isServerCopy(id: id) ? ServerCopyProblem.text(of: $0) : $0.localizedDescription }), (error as? URLError)?.code != .cancelled else { return }
        send(.failed(id: id, problem: problem))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        DispatchQueue.main.async { MainActor.assumeIsolated { Self.backgroundEventsFinished() } }
    }

    /// An error page also arrives as a finished file.
    static func check(_ file: URL, status: Int) throws {
        guard (200..<300).contains(status) else { throw LiveStreamCapture.Failure.refused(status) }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard TransportStream.isRecognized(try handle.read(upToCount: TransportStream.headLength) ?? Data()) else { throw LiveStreamCapture.Failure.notVideo }
    }
}
