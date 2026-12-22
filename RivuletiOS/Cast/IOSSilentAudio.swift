// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import AVFoundation

/// Silence played for as long as a Chromecast plays. iOS puts an app to sleep once it makes no sound,
/// which would cut the Lock Screen controls and the channel this device passes on.
@MainActor
final class IOSSilentAudio {
    private var player: AVAudioPlayer?
    private var interruption: NSObjectProtocol?

    func start() {
        guard player == nil, let player = try? AVAudioPlayer(data: Self.oneSecondOfSilence) else { return }
        self.player = player
        player.numberOfLoops = -1
        play()
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard type == AVAudioSession.InterruptionType.ended.rawValue else { return }
            MainActor.assumeIsolated { self?.play() }
        }
    }

    func stop() {
        player?.stop()
        player = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
    }

    /// Again after another player let go of the audio session.
    func play() {
        guard let player else { return }
        let session = AVAudioSession.sharedInstance()
        if session.category != .playback { try? session.setCategory(.playback) }
        try? session.setActive(true)
        player.play()
    }

    /// 16-bit mono WAV at 8 kHz.
    private static let oneSecondOfSilence: Data = {
        let rate: UInt32 = 8_000, bytes = rate * 2
        func field<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var data = Data("RIFF".utf8) + field(36 + bytes) + Data("WAVEfmt ".utf8) + field(UInt32(16))
        data += field(UInt16(1)) + field(UInt16(1)) + field(rate) + field(bytes) + field(UInt16(2)) + field(UInt16(16))
        data += Data("data".utf8) + field(bytes)
        return data + Data(count: Int(bytes))
    }()
}
