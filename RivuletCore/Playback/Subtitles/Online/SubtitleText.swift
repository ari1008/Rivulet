// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import Foundation

/// Reads a subtitle's text whatever its encoding. About half of the older French ones are not in UTF-8:
/// read as such, every accent is lost.
nonisolated enum SubtitleText {
    /// `language` (ISO 639-1) says which old encoding a file that isn't Unicode was written in.
    static func decode(_ data: Data, language: String?) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        for encoding in language.map(encodings) ?? [] {
            if let text = String(data: data, encoding: encoding) { return text }
        }
        // Short files can fool the guess, so it leans towards the device's language.
        var options: [StringEncodingDetectionOptionsKey: Any] = [.allowLossyKey: false]
        options[.likelyLanguageKey] = Locale.current.language.languageCode?.identifier(.alpha2)
        var guess: NSString?
        let found = NSString.stringEncoding(for: data, encodingOptions: options, convertedString: &guess, usedLossyConversion: nil)
        if found != 0, let guess { return guess as String }
        return String(data: data, encoding: .isoLatin1)
    }

    /// The encodings a language's old files use, the likeliest first.
    private static func encodings(_ language: String) -> [String.Encoding] {
        switch language {
        case "pl", "cs", "sk", "hu", "ro", "hr", "sl", "bs": [.windowsCP1250]
        case "ru", "uk", "bg", "sr", "mk", "be": [.windowsCP1251]
        case "el": [.windowsCP1253]
        case "tr": [.windowsCP1254]
        case "he": [windows(.windowsHebrew)]
        case "ar", "fa": [windows(.windowsArabic)]
        case "vi": [windows(.windowsVietnamese)]
        case "th": [windows(.dosThai)]
        case "ja": [.shiftJIS, .japaneseEUC]
        case "ko": [windows(.dosKorean), windows(.EUC_KR)]
        case "zh": [windows(.GB_18030_2000), windows(.big5)]
        default: [.windowsCP1252]
        }
    }

    private static func windows(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }
}
