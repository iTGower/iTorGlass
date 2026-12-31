// SPDX-FileCopyrightText: 2026 Mamontov & iTG
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum ExternalLinks {
    static let website = URL(string: "https://mamontov-design.github.io/Shatl/")!
    static let sourceCode = URL(string: "https://github.com/mamontov-design/Shatl")!
    static let appearanceSettings = URL(string: "https://mamontov-design.github.io/Shatl/")!

    private static func isRussian(_ localeOverride: LocaleOverride) -> Bool {
        if let id = localeOverride.localeIdentifier {
            return id == "ru"
        }
        return Locale.preferredLanguages.first?.hasPrefix("ru") == true
    }

    static func privacy(localeOverride: LocaleOverride) -> URL {
        let lang = isRussian(localeOverride) ? "ru/" : ""
        return URL(string: "https://mamontov-design.github.io/Shatl/" + lang + "privacy/")!
    }

    static func terms(localeOverride: LocaleOverride) -> URL {
        let lang = isRussian(localeOverride) ? "ru/" : ""
        return URL(string: "https://mamontov-design.github.io/Shatl/" + lang + "terms/")!
    }
}
