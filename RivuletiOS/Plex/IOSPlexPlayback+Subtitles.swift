// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Subtitles this device adds to a title: found online with the person's own accounts, or picked from a folder.
/// They are the player's, not the server's: no server stream id, and off means off for both.
extension IOSPlexPlayback {
    // MARK: - Finding online

    /// Whether the online sources can know this title: a movie or an episode in one file.
    var findsSubtitles: Bool { request.addedSubtitlesKey != nil && TrackedTitle(request.item) != nil }
    var addsSubtitleFiles: Bool { request.addedSubtitlesKey != nil }
    /// One found online is on, so "find" means the next one.
    var hasFoundSubtitle: Bool { selectedAddedSubtitle.flatMap(added)?.onlineID != nil }

    func makeSubtitleFinder() -> OnlineSubtitleFinder {
        let intent = TrackIntentStore.effectiveSubtitleIntent
        let preferred = SubtitleSearchLanguage.alpha2(preferred: intent.language, device: TrackLanguage.device)
        let hearingImpaired = switch intent {
        case .off: false
        case .track(_, _, let hearingImpaired, _), .foreignAudio(_, let hearingImpaired, _): hearingImpaired
        }
        let request = request
        return OnlineSubtitleFinder(
            languages: preferred == "en" ? ["en"] : [preferred, "en"],
            sources: { SubtitleAccounts.shared.sources },
            query: { await SubtitleQuery.make(for: request, languages: $0, prefersHearingImpaired: hearingImpaired) },
            install: { [weak self] file, online, name in
                // Another title may have started while this one downloaded.
                guard let self, self.request.id == request.id else { return false }
                return self.addSubtitle(file, name: name, language: online.language, from: online)
            })
    }

    /// Finds and turns on the best subtitle in one tap. When one is on already, the next best.
    func findSubtitle() {
        guard findTask == nil else { return }
        note(String(localized: "Searching for Subtitles…"), symbol: "magnifyingglass")
        let finder = finder
        findTask = Task { [weak self] in
            let outcome = await finder.takeNext()
            guard let self else { return }
            findTask = nil
            guard !Task.isCancelled else { return }
            switch outcome {
            case .installed(let item):
                note(String(localized: "Subtitles On"), item.summary, symbol: "captions.bubble.fill")
            case .nothingLeft where !finder.hasSources:
                note(String(localized: "No Subtitle Service"), String(localized: "Add one in Account > Subtitles."), symbol: "captions.bubble")
            case .nothingLeft:
                let language = SubtitleLanguageName.display(finder.languages.first ?? "")
                note(finder.installed == nil ? String(localized: "No Subtitles Found") : String(localized: "No Other Subtitles"),
                     language, symbol: "captions.bubble")
            case .failed(let error):
                note(String(localized: "Search Failed"), error.localizedDescription, symbol: "exclamationmark.triangle")
            }
        }
    }

    // MARK: - From a folder

    /// Reads what the file picker gave, and turns it on.
    func openSubtitleFiles(_ picked: Result<[URL], any Error>) {
        guard let urls = try? picked.get(), !urls.isEmpty else { return }
        let request = request
        Task {
            let query = SubtitleQuery.named(request)
            let read = await Task.detached { () -> (file: SubtitleFile, language: String?)? in
                let files = urls.compactMap { url -> (name: String, data: Data)? in
                    let isScoped = url.startAccessingSecurityScopedResource()
                    defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= SubtitleFile.maxBytes,
                          let data = try? Data(contentsOf: url) else { return nil }
                    return (url.lastPathComponent, data)
                }
                guard let file = try? SubtitleFile.read(files, for: query) else { return nil }
                return (file, SubtitleLanguageName.detect(fileName: file.name, text: file.spokenText))
            }.value
            guard self.request.id == request.id else { return }
            if let read, addSubtitle(read.file, name: read.file.name, language: read.language) {
                note(String(localized: "Subtitles On"), read.file.name, symbol: "captions.bubble.fill")
            } else {
                note(String(localized: "Couldn't Open Subtitles"), SubtitleSourceError.unreadable.localizedDescription,
                     symbol: "exclamationmark.triangle")
            }
        }
    }

    func removeAddedSubtitle(track: Int) {
        guard let file = addedSubtitle(track: track), let key = request.addedSubtitlesKey, let url = addedURL(file.id) else { return }
        if selectedAddedSubtitle == file.id {
            player.selectSubtitleTrack(id: nil)
            useAddedSubtitle(nil)
        }
        player.removeAddedSubtitle(url)
        SubtitleDelay.set(0, forKey: file.id.uuidString)
        addedStore.remove(file.id, from: key)
    }

    // MARK: - Delay

    /// AVPlayer draws a transcode's own subtitles, and a TV draws its own: neither can be moved from here.
    var canDelaySubtitles: Bool {
        selectedSubtitleID != nil && !player.screen.isElsewhere && (request.plan == .original || selectedAddedSubtitle != nil)
    }

    func stepSubtitleDelay(_ steps: Int) {
        subtitleDelay = SubtitleDelay.rounded(subtitleDelay + Double(steps) * SubtitleDelay.step)
        SubtitleDelay.set(subtitleDelay, forKey: delayKey)
    }

    /// A file's delay is its own: another subtitle of the same title needs another one.
    private var delayKey: String { selectedAddedSubtitle?.uuidString ?? request.addedSubtitlesKey ?? request.id }

    // MARK: - Playing them

    private func added(_ id: UUID) -> AddedSubtitle? {
        request.addedSubtitlesKey.flatMap { addedStore.title($0).files.first { $0.id == id } }
    }

    func addedURL(_ id: UUID) -> URL? {
        guard let key = request.addedSubtitlesKey, let file = added(id) else { return nil }
        return addedStore.url(of: file, in: key)
    }

    /// The player's track for an added file.
    func trackID(_ id: UUID) -> Int? { addedURL(id).flatMap(player.trackID(ofAdded:)) }

    func addedSubtitle(track: Int) -> AddedSubtitle? {
        guard track < 0, let key = request.addedSubtitlesKey else { return nil }
        return addedStore.title(key).files.first { player.trackID(ofAdded: addedStore.url(of: $0, in: key)) == track }
    }

    /// Hands the next load this title's files, and the one to turn on again.
    func prepareAddedSubtitles() {
        let key = request.addedSubtitlesKey
        player.setAddedSubtitles(key.map { key in addedStore.title(key).files.map { sidecar($0, key) } } ?? [])
        pendingAddedSubtitle = selectedAddedSubtitle
        subtitleDelay = SubtitleDelay.value(forKey: delayKey)
    }

    private func sidecar(_ file: AddedSubtitle, _ key: String) -> SubtitleSidecar {
        SubtitleSidecar(url: addedStore.url(of: file, in: key), name: file.name, language: file.language, isForced: file.isForced,
                        isHearingImpaired: file.isHearingImpaired, isDefault: false, formatHint: file.format.rawValue)
    }

    private func addSubtitle(_ file: SubtitleFile, name: String, language: String?, from online: OnlineSubtitle? = nil) -> Bool {
        guard let key = request.addedSubtitlesKey,
              let added = try? addedStore.add(file, name: name, language: language, from: online, to: key) else { return false }
        player.addSubtitle(sidecar(added, key))
        turnOn(added)
        return true
    }

    /// Records which added file is on; nil when it is one of the server's, or none.
    func useAddedSubtitle(_ id: UUID?) {
        selectedAddedSubtitle = id
        pendingAddedSubtitle = nil
        if let key = request.addedSubtitlesKey { addedStore.select(id, in: key) }
        subtitleDelay = SubtitleDelay.value(forKey: delayKey)
    }

    func turnOn(_ file: AddedSubtitle) {
        // On a transcode, the server's subtitle can be drawn into the picture: only a restart without it takes it off.
        let serverDraws = request.plan != .original && selectedAddedSubtitle == nil && selectedSubtitleID != nil
        useAddedSubtitle(file.id)
        subtitlesPickedOff = false
        if let language = file.language {
            let audio = audioLanguage
            TrackIntentStore.savePick(MediaTrack(id: 0, name: file.name, language: language, languageCode: language,
                                                 isForced: file.isForced, isHearingImpaired: file.isHearingImpaired),
                                      audioLanguage: audio)
        }
        let isOnTV = player.screen.isElsewhere && addedURL(file.id).map(player.streamCarries) == false
        if serverDraws || isOnTV { return restartWithAddedSubtitle() }
        if let track = trackID(file.id) { player.selectSubtitleTrack(id: track) }
    }
}

extension RankedSubtitle {
    /// "French · SubDL · Same release", for a note or a row.
    var summary: String {
        [SubtitleLanguageName.display(subtitle.language), sources.map(\.name).joined(separator: ", "), match.label]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension RankedSubtitle.Match {
    var label: String? {
        switch self {
        case .exact: String(localized: "Exact match")
        case .sameRelease: String(localized: "Same release")
        case .sameOrigin: String(localized: "Similar release")
        case .unknown: nil
        case .differentRelease: String(localized: "Other release")
        }
    }
}
