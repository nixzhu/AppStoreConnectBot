import Foundation
import ArgumentParser
import Bagbutik

enum TextUpdate: Equatable, Sendable {
    case value(String)
    case clear

    var value: String? {
        if case .value(let value) = self {
            value
        } else {
            nil
        }
    }
}

struct LocaleFields: Equatable, Sendable {
    var name: TextUpdate?
    var subtitle: TextUpdate?
    var privacyPolicyURL: TextUpdate?
    var privacyPolicyText: TextUpdate?
    var privacyChoicesURL: TextUpdate?
    var description: TextUpdate?
    var keywords: TextUpdate?
    var promotionalText: TextUpdate?
    var whatsNew: TextUpdate?
    var supportURL: TextUpdate?
    var marketingURL: TextUpdate?

    var hasAppInfo: Bool {
        name != nil
            || subtitle != nil
            || privacyPolicyURL != nil
            || privacyPolicyText != nil
            || privacyChoicesURL != nil
    }

    var hasVersionText: Bool {
        description != nil
            || keywords != nil
            || promotionalText != nil
            || whatsNew != nil
            || supportURL != nil
            || marketingURL != nil
    }
}

struct PreviewFile: Equatable, Sendable {
    var url: URL
    var frame: String?
}

struct MediaSet<File: Sendable>: Sendable {
    var locale: String
    var display: StoreDisplay
    /// `nil` clears the set. A non-nil array is the replacement, in store order.
    var files: [File]?
}

struct ReviewInput: Sendable {
    var notes: TextUpdate?
    var demoAccountName: TextUpdate?
    var demoAccountPassword: TextUpdate?
    var demoAccountRequired: Bool?
    var contactFirstName: TextUpdate?
    var contactLastName: TextUpdate?
    var contactPhone: TextUpdate?
    var contactEmail: TextUpdate?
    /// `nil` leaves attachments alone. An empty array clears them.
    var attachments: [URL]?

    var hasFields: Bool {
        notes != nil
            || demoAccountName != nil
            || demoAccountPassword != nil
            || demoAccountRequired != nil
            || contactFirstName != nil
            || contactLastName != nil
            || contactPhone != nil
            || contactEmail != nil
    }
}

enum StoreDisplay: String, CaseIterable, Sendable {
    case iphone67 = "iphone-67"
    case iphone65 = "iphone-65"
    case iphone61 = "iphone-61"
    case iphone58 = "iphone-58"
    case iphone55 = "iphone-55"
    case iphone47 = "iphone-47"
    case iphone40 = "iphone-40"
    case iphone35 = "iphone-35"
    case ipad129 = "ipad-129"
    case ipad1292g = "ipad-129-2g"
    case ipad11 = "ipad-11"
    case ipad105 = "ipad-105"
    case ipad97 = "ipad-97"
    case mac
    case appleTV = "apple-tv"
    case vision

    var allowedPlatform: AppPlatform? {
        switch self {
        case .iphone67, .iphone65, .iphone61, .iphone58, .iphone55, .iphone47, .iphone40, .iphone35,
             .ipad129, .ipad1292g, .ipad11, .ipad105, .ipad97:
            .iOS
        case .mac:
            .macOS
        case .appleTV, .vision:
            nil
        }
    }

    var screenshotDisplayType: ScreenshotDisplayType {
        switch self {
        case .iphone67:
            .appIphone67
        case .iphone65:
            .appIphone65
        case .iphone61:
            .appIphone61
        case .iphone58:
            .appIphone58
        case .iphone55:
            .appIphone55
        case .iphone47:
            .appIphone47
        case .iphone40:
            .appIphone40
        case .iphone35:
            .appIphone35
        case .ipad129:
            .appIpadPro3Gen129
        case .ipad1292g:
            .appIpadPro129
        case .ipad11:
            .appIpadPro3Gen11
        case .ipad105:
            .appIpad105
        case .ipad97:
            .appIpad97
        case .mac:
            .appDesktop
        case .appleTV:
            .appAppleTV
        case .vision:
            .appAppleVisionPro
        }
    }

    var previewType: PreviewType {
        switch self {
        case .iphone67:
            .iPhone67
        case .iphone65:
            .iPhone65
        case .iphone61:
            .iPhone61
        case .iphone58:
            .iPhone58
        case .iphone55:
            .iPhone55
        case .iphone47:
            .iPhone47
        case .iphone40:
            .iPhone40
        case .iphone35:
            .iPhone35
        case .ipad129:
            .iPadPro3Gen129
        case .ipad1292g:
            .iPadPro129
        case .ipad11:
            .iPadPro3Gen11
        case .ipad105:
            .iPad105
        case .ipad97:
            .iPad97
        case .mac:
            .desktop
        case .appleTV:
            .appleTV
        case .vision:
            .appleVisionPro
        }
    }
}

struct PrepareVersionInput: Sendable {
    var platform: AppPlatform
    var version: String
    var copyright: TextUpdate?
    var locales: [String: LocaleFields]
    var localeOrder: [String]
    var screenshots: [MediaSet<URL>]
    var previews: [MediaSet<PreviewFile>]
    var review: ReviewInput

    var writesAppInfo: Bool {
        locales.values.contains(where: \.hasAppInfo)
    }

    static func parse(
        platform: AppPlatform,
        version: String,
        copyright: String?,
        name: [String],
        subtitle: [String],
        privacyPolicyURL: [String],
        privacyPolicyText: [String],
        privacyChoicesURL: [String],
        description: [String],
        keywords: [String],
        promotionalText: [String],
        whatsNew: [String],
        supportURL: [String],
        marketingURL: [String],
        screenshot: [String],
        preview: [String],
        reviewNotes: String?,
        demoAccountName: String?,
        demoAccountPassword: String?,
        demoAccountRequired: Bool?,
        contactFirstName: String?,
        contactLastName: String?,
        contactPhone: String?,
        contactEmail: String?,
        reviewAttachment: [String]
    ) throws -> PrepareVersionInput {
        var locales: [String: LocaleFields] = [:]
        var localeOrder: [String] = []

        func assign(
            _ rawValues: [String],
            option: String,
            to keyPath: WritableKeyPath<LocaleFields, TextUpdate?>
        ) throws {
            for raw in rawValues {
                let (locale, update) = try localeText(raw, option: option)
                var fields = locales[locale] ?? LocaleFields()
                if fields[keyPath: keyPath] != nil {
                    throw ValidationError("`\(option)` is set twice for `\(locale)`.")
                }
                fields[keyPath: keyPath] = update
                if locales[locale] == nil {
                    localeOrder.append(locale)
                }
                locales[locale] = fields
            }
        }

        try assign(name, option: "--name", to: \.name)
        try assign(subtitle, option: "--subtitle", to: \.subtitle)
        try assign(privacyPolicyURL, option: "--privacy-policy-url", to: \.privacyPolicyURL)
        try assign(privacyPolicyText, option: "--privacy-policy-text", to: \.privacyPolicyText)
        try assign(privacyChoicesURL, option: "--privacy-choices-url", to: \.privacyChoicesURL)
        try assign(description, option: "--description", to: \.description)
        try assign(keywords, option: "--keywords", to: \.keywords)
        try assign(promotionalText, option: "--promotional-text", to: \.promotionalText)
        try assign(whatsNew, option: "--whats-new", to: \.whatsNew)
        try assign(supportURL, option: "--support-url", to: \.supportURL)
        try assign(marketingURL, option: "--marketing-url", to: \.marketingURL)

        let screenshots = try mediaSets(
            screenshot,
            option: "--screenshot",
            platform: platform,
            kind: "screenshots",
            maximum: 10,
            file: { value, label in
                try fileURL(value, option: label, kind: "Screenshot", extensions: ["png", "jpg", "jpeg"])
            }
        )
        let previews = try mediaSets(
            preview,
            option: "--preview",
            platform: platform,
            kind: "previews",
            maximum: 3,
            file: { value, label in
                try previewFile(value, option: label)
            }
        )

        var review = try ReviewInput(
            notes: plainText(reviewNotes, option: "--review-notes", fileBacked: true),
            demoAccountName: plainText(demoAccountName, option: "--demo-account-name", fileBacked: false),
            demoAccountPassword: plainText(demoAccountPassword, option: "--demo-account-password", fileBacked: false),
            demoAccountRequired: demoAccountRequired,
            contactFirstName: plainText(contactFirstName, option: "--contact-first-name", fileBacked: false),
            contactLastName: plainText(contactLastName, option: "--contact-last-name", fileBacked: false),
            contactPhone: plainText(contactPhone, option: "--contact-phone", fileBacked: false),
            contactEmail: plainText(contactEmail, option: "--contact-email", fileBacked: false),
            attachments: attachments(reviewAttachment)
        )
        if review.demoAccountRequired == nil,
           review.demoAccountName?.value != nil || review.demoAccountPassword?.value != nil
        {
            review.demoAccountRequired = true
        }

        return try PrepareVersionInput(
            platform: platform,
            version: version,
            copyright: plainText(copyright, option: "--copyright", fileBacked: false),
            locales: locales,
            localeOrder: localeOrder,
            screenshots: screenshots,
            previews: previews,
            review: review
        )
    }
}

private struct MediaKey: Hashable {
    var locale: String
    var display: StoreDisplay
}

private func mediaSets<File>(
    _ rawValues: [String],
    option: String,
    platform: AppPlatform,
    kind: String,
    maximum: Int,
    file: (String, String) throws -> File
) throws -> [MediaSet<File>] {
    var order: [MediaKey] = []
    var files: [MediaKey: [File]] = [:]
    var clears = Set<MediaKey>()

    for raw in rawValues {
        let (locale, display, value) = try splitMedia(raw, option: option, platform: platform)
        let key = MediaKey(locale: locale, display: display)
        let label = "`\(option)` `\(locale)` `\(display.rawValue)`"
        if !order.contains(key) {
            order.append(key)
        }
        if value.isEmpty {
            if files[key]?.isEmpty == false {
                throw ValidationError("\(label) clears the set and also lists a file.")
            }
            clears.insert(key)
        } else {
            if clears.contains(key) {
                throw ValidationError("\(label) clears the set and also lists a file.")
            }
            try files[key, default: []].append(file(value, label))
        }
    }

    return try order.map { key in
        let label = "`\(key.locale)` `\(key.display.rawValue)`"
        if clears.contains(key) {
            return MediaSet(locale: key.locale, display: key.display, files: nil)
        }
        let set = files[key] ?? []
        if set.count > maximum {
            throw ValidationError("\(label) has \(set.count) \(kind). A set can contain at most \(maximum).")
        }
        return MediaSet(locale: key.locale, display: key.display, files: set)
    }
}

private func splitMedia(
    _ raw: String,
    option: String,
    platform: AppPlatform
) throws -> (locale: String, display: StoreDisplay, value: String) {
    guard let separator = raw.firstIndex(of: "=") else {
        throw ValidationError("`\(option)` must be locale/size=@file.")
    }

    let head = String(raw[..<separator])
    let value = String(raw[raw.index(after: separator)...])
    guard let slash = head.firstIndex(of: "/") else {
        throw ValidationError("`\(option)` must be locale/size=@file.")
    }

    let locale = String(head[..<slash])
    let size = String(head[head.index(after: slash)...])
    guard !locale.isEmpty else {
        throw ValidationError("`\(option)` is missing a locale.")
    }
    guard let display = StoreDisplay(rawValue: size) else {
        let names = StoreDisplay.allCases.map(\.rawValue).joined(separator: ", ")
        throw ValidationError("Unknown size `\(size)`. Use \(names).")
    }

    if display.allowedPlatform == nil {
        throw ValidationError("`\(display.rawValue)` is not an iOS or macOS size.")
    }
    if display.allowedPlatform != platform {
        throw ValidationError("`\(display.rawValue)` is not a \(platform.rawValue) size.")
    }
    return (locale, display, value)
}

private func localeText(_ raw: String, option: String) throws -> (String, TextUpdate) {
    guard let separator = raw.firstIndex(of: "=") else {
        throw ValidationError("`\(option)` must be locale=value.")
    }

    let locale = String(raw[..<separator])
    let value = String(raw[raw.index(after: separator)...])
    guard !locale.isEmpty else {
        throw ValidationError("`\(option)` is missing a locale.")
    }

    if value.isEmpty {
        return (locale, .clear)
    }
    if value.hasPrefix("@") {
        return try (locale, .value(readText(value, option: option)))
    }
    return (locale, .value(value))
}

private func plainText(_ raw: String?, option: String, fileBacked: Bool) throws -> TextUpdate? {
    guard let raw else { return nil }

    if raw.isEmpty {
        return .clear
    }
    if fileBacked, raw.hasPrefix("@") {
        return try .value(readText(raw, option: option))
    }
    return .value(raw)
}

private func previewFile(_ value: String, option: String) throws -> PreviewFile {
    let path: String
    let frame: String?
    if let marker = value.range(of: ",frame=") {
        path = String(value[..<marker.lowerBound])
        frame = String(value[marker.upperBound...])
        if frame?.isEmpty == true {
            throw ValidationError("\(option) is missing a preview frame.")
        }
    } else {
        path = value
        frame = nil
    }
    let url = try fileURL(path, option: option, kind: "Preview", extensions: ["mov", "mp4", "m4v"])
    return PreviewFile(url: url, frame: frame)
}

private func attachments(_ rawValues: [String]) throws -> [URL]? {
    if rawValues.isEmpty {
        return nil
    }
    let clears = rawValues.filter(\.isEmpty)
    let paths = rawValues.filter { !$0.isEmpty }
    if !clears.isEmpty, !paths.isEmpty {
        throw ValidationError("`--review-attachment` clears the attachments and also lists a file.")
    }
    if paths.isEmpty {
        return []
    }
    return try paths.map {
        try fileURL($0, option: "`--review-attachment`", kind: "Review attachment", extensions: nil)
    }
}

private func readText(_ path: String, option: String) throws -> String {
    let url = try fileURL(path, option: option, kind: "Text", extensions: nil)
    do {
        return try String(contentsOf: url, encoding: .utf8)
    } catch {
        throw ValidationError("Could not read `\(url.path)` as UTF-8.")
    }
}

private func fileURL(
    _ rawPath: String,
    option: String,
    kind: String,
    extensions: [String]?
) throws -> URL {
    guard rawPath.hasPrefix("@") else {
        throw ValidationError("\(option) file path must start with @.")
    }

    let expanded = NSString(string: String(rawPath.dropFirst())).expandingTildeInPath
    let url = URL(fileURLWithPath: expanded)
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
        throw ValidationError("File not found: `\(url.path)`.")
    }
    guard !isDirectory.boolValue else {
        throw ValidationError("\(kind) must be a file: `\(url.path)`.")
    }

    if let extensions {
        let ext = url.pathExtension.lowercased()
        guard extensions.contains(ext) else {
            let names = extensions.sorted().joined(separator: ", ")
            throw ValidationError("\(kind) must be \(names): `\(url.lastPathComponent)`.")
        }
    }
    return url
}
