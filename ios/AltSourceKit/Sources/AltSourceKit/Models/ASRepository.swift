//
//  Repository.swift
//  Feather
//
//  Created by Lakhan Lothiyi on 19/04/2025.
//

import Foundation
import SwiftUI

// Evidently, every repo is silly, they all have slightly different formats :c
// only altstore repo (ofc) has the correct format.
// we're going to use a defensive approach and try to parse many repos.

// MARK: - Repository

public struct ASRepository: Sendable, Decodable, Hashable, Identifiable {
    // Core data
    public var id: String?
    public var name: String?

    // descriptive fields
    public var subtitle: String?
    public var description: String?
    public var website: URL?
    public var iconURL: URL?
    public var headerURL: URL?
    public var tintColor: Color?

    // special fields
    public var patreonURL: URL?
    public var userInfo: UserInfo?

    // apps, news etc.
    public var apps: [App]
    public var featuredApps: [App.ID]?
    public var news: [News]?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id)
        self.name = try container.decodeIfPresent(String.self, forKey: .name)

        self.subtitle = try container.decodeIfPresent(
            String.self,
            forKey: .subtitle
        )
        self.description = try container.decodeIfPresent(
            String.self,
            forKey: .description
        )
        self.website = try container.decodeIfPresent(URL.self, forKey: .website)
        self.iconURL = try container.decodeIfPresent(
            URL.self,
            forKey: .iconURL
        )
        self.headerURL = try container.decodeIfPresent(
            URL.self,
            forKey: .headerURL
        )
        self.tintColor =
            try container.decodeIfPresent(Color.self, forKey: .tintColor)

        let patreonString = try container.decodeIfPresent(String.self, forKey: .patreonURL)
        
        // another case of inconsistent altstore stuff
        if
            let string = patreonString,
            !string.isEmpty,
            let url = URL(string: string)
        {
            self.patreonURL = url
        } else {
            self.patreonURL = nil
        }

        self.userInfo = try container.decodeIfPresent(
            UserInfo.self,
            forKey: .userInfo
        )

        let decodedApps = try container.decodeIfPresent([App].self, forKey: .apps)
        guard
            let apps = decodedApps,
            !apps.isEmpty
        else {
            throw NSError(
                domain: "FeatherSources",
                code: 44521,
                userInfo: [
                    NSLocalizedDescriptionKey: "This source does not contain any apps."
                ]
            )
        }
        
        self.apps = App.identified(apps)
        self.featuredApps =
            try container.decodeIfPresent([App.ID].self, forKey: .featuredApps) ?? []
        self.news = try container.decodeIfPresent([News].self, forKey: .news) ?? []
    }

    public enum CodingKeys: String, CodingKey {
        case id = "identifier"
        case name,
             subtitle,
             description,
             website,
             patreonURL,
             userInfo,
             iconURL,
             headerURL,
             tintColor,
             apps,
             featuredApps,
             news
    }
    
    public var currentIconURL: URL? {
        iconURL ?? apps.first?.iconURL
    }

    //    func encode(to encoder: any Encoder) throws {
    //        var container = encoder.container(keyedBy: CodingKeys.self)
    //        try container.encode(id, forKey: .id)
    //        try container.encode(name, forKey: .name)
    //
    //        try container.encodeIfPresent(subtitle, forKey: .subtitle)
    //        try container.encodeIfPresent(description, forKey: .description)
    //        try container.encodeIfPresent(website, forKey: .website)
    //
    //        try container.encodeIfPresent(patreonURL, forKey: .patreonURL)
    //        try container.encodeIfPresent(userInfo, forKey: .userInfo)
    //
    //        try container.encodeIfPresent(apps, forKey: .apps)
    //        try container.encodeIfPresent(featuredApps, forKey: .featuredApps)
    //        try container.encodeIfPresent(news, forKey: .news)
    //    }
}

// MARK: - App

extension ASRepository {
    public struct App: Sendable, Decodable, Hashable, Identifiable {
        /// Tells the apps of one source apart, and stays the same when the source is loaded again.
        public internal(set) var key = ""
        
        public var id: String?
        public var name: String?

        public var subtitle: String?
        public var description: String?

        public var developer: String?

        public var versions: [Version]?

        public var version: String?

        public var versionDate: DateParsed?

        public var versionDescription: String?

        public var downloadURL: URL?

        public var localizedDescription: String?

        public var iconURL: URL?

        public var tintColor: Color?

        public var size: Int64?

        public var category: String?

        public var beta: Bool?

        public var permissions: [Permission]?

        public var appPermissions: AppPermissions?

        public var screenshots: Screenshots?

        public var screenshotURLs: [URL]?
        
        public var marketplaceID: String?

        public struct Screenshots: Decodable, Hashable, Sendable {
            public var iPhone: [URL]?
            public var iPad: [URL]?

            /// The address, or an object with the address and the size.
            private struct Item: Decodable {
                let url: URL?

                init(from decoder: any Decoder) throws {
                    if let text = try? decoder.singleValueContainer().decode(String.self) {
                        url = URL(string: text)
                    } else {
                        let container = try? decoder.container(keyedBy: CodingKeys.self)
                        url = (try? container?.decode(URL.self, forKey: .imageURL)) ?? (try? container?.decode(URL.self, forKey: .url))
                    }
                }
            }

            /// Either a list for the iPhone, or an object with lists for iPhone and iPad.
            public init(from decoder: any Decoder) throws {
                if let items = try? decoder.singleValueContainer().decode([Item].self) {
                    self.iPhone = items.compactMap(\.url)
                } else if let container = try? decoder.container(keyedBy: CodingKeys.self) {
                    self.iPhone = (try? container.decode([Item].self, forKey: .iPhone))?.compactMap(\.url)
                    self.iPad = (try? container.decode([Item].self, forKey: .iPad))?.compactMap(\.url)
                }
            }

            public enum CodingKeys: String, CodingKey {
                case iPhone = "iphone"
                case iPad = "ipad"
                case url, imageURL
            }
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decodeIfPresent(String.self, forKey: .id)
            self.name = try container.decodeIfPresent(String.self, forKey: .name)

            self.subtitle = try container.decodeIfPresent(
                String.self,
                forKey: .subtitle
            )
            self.description = try container.decodeIfPresent(
                String.self,
                forKey: .description
            )

            self.developer = try container.decodeIfPresent(String.self, forKey: .developer)

            self.versions = try container.decodeIfPresent(
                [Version].self,
                forKey: .versions
            )

            self.version = try container.decodeIfPresent(
                String.self,
                forKey: .version
            )

            self.versionDate = try container.decodeIfPresent(
                DateParsed.self,
                forKey: .versionDate
            )

            self.versionDescription = try container.decodeIfPresent(
                String.self,
                forKey: .versionDescription
            )

            self.downloadURL = try container.decodeIfPresent(URL.self, forKey: .downloadURL)

            self.localizedDescription =
                try container.decodeIfPresent(
                    String.self,
                    forKey: .localizedDescription
                )

            self.iconURL = try? container.decode(URL.self, forKey: .iconURL)

            self.tintColor =
                try container.decodeIfPresent(Color.self, forKey: .tintColor)

            self.size =
                (try? container.decodeIfPresent(Int64.self, forKey: .size))
                ?? (try? container.decodeIfPresent(String.self, forKey: .size))
                .flatMap { Int64($0) }

            self.category = try container.decodeIfPresent(
                String.self,
                forKey: .category
            )

            self.beta =
                (try? container.decodeIfPresent(Bool.self, forKey: .beta)) ?? false

            self.permissions = try container.decodeIfPresent(
                [Permission].self,
                forKey: .permissions
            )
            self.appPermissions = try container.decodeIfPresent(
                AppPermissions.self,
                forKey: .appPermissions
            )

            self.screenshots = try container.decodeIfPresent(
                Screenshots.self,
                forKey: .screenshots
            )

            self.screenshotURLs =
                try container.decodeIfPresent([URL].self, forKey: .screenshotURLs)
            
            if
                let marketplaceID = try container.decodeIfPresent(String.self, forKey: .marketplaceID),
                !marketplaceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                throw NSError(
                    domain: "FeatherSources",
                    code: 112789, userInfo: [NSLocalizedDescriptionKey: "AltStore PAL repositories aren't supported: \(id ?? "")"]
                )
            }
        }

        //        func encode(to encoder: any Encoder) throws {
        //            var container = encoder.container(keyedBy: CodingKeys.self)
        //            try container.encode(id, forKey: .id)
        //            try container.encode(name, forKey: .name)
        //
        //            try container.encodeIfPresent(subtitle, forKey: .subtitle)
        //            try container.encodeIfPresent(description, forKey: .description)
        //
        //            try container.encode(developer, forKey: .developer)
        //
        //            try container.encode(versions, forKey: .versions)
        //
        //            try container.encode(version, forKey: .version)
        //
        //            try container.encode(versionDate, forKey: .versionDate)
        //
        //            try container.encodeIfPresent(versionDescription, forKey: .versionDescription)
        //
        //            try container.encode(downloadURL, forKey: .downloadURL)
        //
        //            try container.encode(localizedDescription, forKey: .localizedDescription)
        //
        //            try container.encode(iconURL, forKey: .iconURL)
        //
        //            try container.encodeIfPresent(tintColor, forKey: .tintColor)
        //
        //            if let size = size {
        //                try container.encode(size, forKey: .size)
        //            }
        //
        //            try container.encode(category, forKey: .category)
        //            try container.encode(beta, forKey: .beta)
        //
        //            // try container.encode(permissions, forKey: .permissions)
        //            // try container.encode(appPermissions, forKey: .appPermissions)
        //
        //            try container.encode(screenshots, forKey: .screenshots)
        //        }

        public enum CodingKeys: String, CodingKey {
            case id = "bundleIdentifier"
            case name, subtitle, description
            case developer = "developerName"
            case versions, version, versionDate, versionDescription, downloadURL,
                localizedDescription, iconURL, tintColor, size, category, beta
            case permissions, appPermissions
            case screenshots, screenshotURLs
            case marketplaceID
        }
        
        public var currentAppVersion: Version? {
            versions?.first
        }
        
        public var currentName: String {
            var name = name ?? "Unknown"
            // additional check for blank names
            if name.isEmpty { name = "Unknown" }
            
            if let id, id.hasSuffix("Beta") {
                name += " (BETA)"
            }
            
            return name
        }
        
        public var currentVersion: String? {
            currentAppVersion?.version ?? version
        }
        
        public var currentDownloadUrl: URL? {
            currentAppVersion?.downloadURL ?? downloadURL
        }
        
        public var currentDate: DateParsed? {
            currentAppVersion?.date ?? versionDate
        }
        
        /// The pictures for this kind of device, or those for the other one if there are none.
        public func currentScreenshots(pad: Bool) -> [URL] {
            let lists = [screenshots?.iPhone, screenshots?.iPad].map { $0 ?? [] }
            return [pad ? lists[1] : lists[0], screenshotURLs ?? [], pad ? lists[0] : lists[1]].first { !$0.isEmpty } ?? []
        }

        public var currentDescription: String? {
            subtitle ?? localizedDescription
        }
        
        // "UNIQUE" hahaha
        public var currentUniqueId: String {
            "\(id ?? key).\(downloadURL?.absoluteString ?? key)"
        }

        /// Some sources list every version as an app of its own, hundreds with the same identifier. Those are told
        /// apart by their file, so that a new version in front does not make all the others look changed.
        static func identified(_ apps: [App]) -> [App] {
            func name(_ app: App) -> String { app.id ?? app.name ?? "" }
            var count: [String: Int] = [:], used: Set<String> = []
            for app in apps { count[name(app), default: 0] += 1 }
            used.reserveCapacity(apps.count)
            return apps.map { app in
                let name = name(app)
                let base = count[name] == 1 ? name : "\(name) \(app.currentDownloadUrl?.absoluteString ?? app.currentVersion ?? "")"
                var app = app, number = 2
                app.key = base
                while !used.insert(app.key).inserted {
                    app.key = "\(base) \(number)"
                    number += 1
                }
                return app
            }
        }

        public struct Version: Decodable, Hashable, Identifiable, Comparable, Sendable {
            public var id: String { version + (build ?? "") }
            public var version: String
            public var build: String?
            public var date: DateParsed?
            public var localizedDescription: String?
            public var downloadURL: URL?
            public var size: UInt?
            public var minOSVersion: OSVersion?

            public init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                self.version = try container.decode(String.self, forKey: .version)
                self.build = try container.decodeIfPresent(
                    String.self,
                    forKey: .build
                )
                self.date = try? container.decodeIfPresent(
                    DateParsed.self,
                    forKey: .date
                )
                self.localizedDescription =
                    try container.decodeIfPresent(
                        String.self,
                        forKey: .localizedDescription
                    )
                self.downloadURL = try container.decodeIfPresent(
                    URL.self,
                    forKey: .downloadURL
                )
                self.size =
                    (try? container.decodeIfPresent(UInt.self, forKey: .size))
                    ?? (try? container.decodeIfPresent(String.self, forKey: .size))
                    .flatMap { UInt($0) }
                self.minOSVersion = try container.decodeIfPresent(
                    OSVersion.self,
                    forKey: .minOSVersion
                )
            }

            static public func < (lhs: Self, rhs: Self) -> Bool {
                // compare id
                lhs.id < rhs.id
            }

            public enum CodingKeys: String, CodingKey {
                case version
                case build = "buildVersion"
                case date, localizedDescription, downloadURL, size, minOSVersion
            }
        }
    }
}

// MARK: - News

extension ASRepository {
    public struct News: Sendable, Decodable, Hashable, Identifiable {
        public var id: String
        public var title: String
        public var caption: String
        public var tintColor: Color?
        public var imageURL: URL?
        public var url: URL?
        public var appID: App.ID?
        public var date: DateParsed?
        public var notify: Bool

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.id = try container.decode(String.self, forKey: .id)
            self.title = try container.decode(String.self, forKey: .title)
            self.caption = try container.decode(String.self, forKey: .caption)
            self.tintColor = try container.decodeIfPresent(
                Color.self,
                forKey: .tintColor
            )
            self.imageURL = try container.decodeIfPresent(URL.self, forKey: .imageURL)
            self.url = try container.decodeIfPresent(URL.self, forKey: .url)
            self.appID = try container.decodeIfPresent(App.ID.self, forKey: .appID)
            self.date = try container.decodeIfPresent(DateParsed.self, forKey: .date)
            self.notify =
                try container.decodeIfPresent(Bool.self, forKey: .notify) ?? false
        }

        public enum CodingKeys: String, CodingKey {
            case id = "identifier"
            case title, caption, tintColor, imageURL, url, appID, date, notify
        }
    }
}

extension ASRepository {
    public struct Permission: Decodable, Hashable, Sendable {
        public var type: String
        public var usageDescription: String
    }
}

extension ASRepository {
    public struct AppPermissions: Decodable, Hashable, Sendable {
        public var entitlements: [Entitlement]?
        public var privacy: [Privacy]?

        public struct Entitlement: Decodable, Hashable, Sendable {
            public var name: String

            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                self.name = try container.decode(String.self)
            }
        }

        public struct Privacy: Decodable, Hashable, Sendable {
            public var name: String
            public var usageDescription: String
        }

        public struct PrivacyDictionary: Decodable, Hashable, Sendable {
            private var _permissions: [String: String]
            
            public var privacyArray: [Privacy] {
                _permissions.sorted { $0.key < $1.key }.map { Privacy(name: $0.key, usageDescription: $0.value) }
            }
            
            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                self._permissions = try container.decode([String: String].self)
            }
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.entitlements = try? container.decodeIfPresent(
                [Entitlement].self,
                forKey: .entitlements
            )
            // some people are silly and are using empty dictionaries instead of empty arrays so lets ignore decoding errors
            self.privacy = try? container.decodeIfPresent(
                [Privacy].self,
                forKey: .privacy
            )
            // lets not ignore the silly people
            if self.privacy == nil {
                if let privacyDict = try? container.decodeIfPresent(
                    PrivacyDictionary.self,
                    forKey: .privacy
                ) {
                    self.privacy = privacyDict.privacyArray
                }
            }
        }

        public enum CodingKeys: String, CodingKey {
            case entitlements
            case privacy
        }
    }
}

extension ASRepository {
    public struct UserInfo: Decodable, Hashable, Sendable {
        public var patreonAccessToken: String?
    }
}

// MARK: - DateParsed

// everyone keeps using different formats for dates, even altstore

// taken from meret
public struct DateParsed: Codable, Equatable, Hashable, Comparable, Sendable {
    public let date: Date
    public let rawDate: RawDate
    
    public enum RawDate: Decodable, Hashable, Sendable {
        case number(Double)
        case string(String)
    }
    
    // ISO8601 formatters (more accurate for machine-generated dates)
    private static let isoFormatters: [ISO8601DateFormatter] = [
        {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter
        }(),
        {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            return formatter
        }()
    ]
    
    // legacy formatters
    private static let formatters: [DateFormatter] = {
        let locale = Locale(identifier: "en_US_POSIX")
        let tz = TimeZone(secondsFromGMT: 0)
        
        return [
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "yyyy-MM-dd",
            "EEE, dd MMM yyyy HH:mm:ss zzz", // RFC1123
            "EEE MMM dd HH:mm:ss Z yyyy",    // Twitter
            "yyyy-MM-dd HH:mm:ss",
        ].map {
            let formatter = DateFormatter()
            formatter.dateFormat = $0
            formatter.locale = locale
            formatter.timeZone = tz
            return formatter
        }
    }()
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        
        // prevent nil
        if container.decodeNil() {
            throw DecodingError.valueNotFound(
                Date.self,
                .init(
                    codingPath: decoder.codingPath,
                    debugDescription: "Found nil for date. Mark the date optional."
                )
            )
        }
        
        // Strings first: nearly all dates are strings, and a failed attempt is slow.
        guard let string = try? container.decode(String.self) else {
            // timestamp (e.g., 1699999999.0)
            let timestamp = try container.decode(Double.self)
            self.date = Date(timeIntervalSince1970: timestamp)
            self.rawDate = .number(timestamp)
            return
        }
        
        // string formats
        let dateString = string.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rawDate = .string(dateString)
        
        if let date = Self.quickDate(dateString) {
            self.date = date
            return
        }
        
        // ISO8601 formatters
        for formatter in Self.isoFormatters {
            if let date = formatter.date(from: dateString) {
                self.date = date
                return
            }
        }
        
        // legacy formatters
        for formatter in Self.formatters {
            if let date = formatter.date(from: dateString) {
                self.date = date
                return
            }
        }
        
        // numeric timestamp string
        if let timestamp = Double(dateString) {
            self.date = Date(timeIntervalSince1970: timestamp)
            return
        }
        
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Failed to decode date from: \(dateString)"
        )
    }
    
    /// Reads "2026-12-27" and "2026-12-27T17:48:46Z" (also with fractions or an offset like +01:00).
    /// The formatters need so long that sources with thousands of apps took seconds. They get everything else.
    static func quickDate(_ string: String) -> Date? {
        var string = string
        return string.withUTF8 { text -> Date? in
            func number(_ start: Int, _ length: Int) -> Int? {
                guard start + length <= text.count else { return nil }
                var value = 0
                for byte in text[start..<start + length] {
                    guard (48...57).contains(byte) else { return nil }
                    value = value * 10 + Int(byte) - 48
                }
                return value
            }
            func has(_ character: Unicode.Scalar, at index: Int) -> Bool {
                index < text.count && text[index] == UInt8(ascii: character)
            }
            guard
                let year = number(0, 4), has("-", at: 4), let month = number(5, 2), has("-", at: 7), let day = number(8, 2),
                year >= 1900, (1...12).contains(month)
            else { return nil }
            let isLeap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            let days = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
            guard (1...days[month - 1]).contains(day) else { return nil }
            
            // Days since 1970, counted in years that start in March.
            let shifted = month > 2 ? year : year - 1
            let era = shifted / 400, yearOfEra = shifted - era * 400  // the calendar repeats every 400 years
            let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
            var seconds = Double((era * 146_097 + dayOfEra - 719_468) * 86_400)
            if text.count == 10 { return Date(timeIntervalSince1970: seconds) }
            
            guard
                has("T", at: 10), let hour = number(11, 2), has(":", at: 13), let minute = number(14, 2), has(":", at: 16),
                let second = number(17, 2), hour < 24, minute < 60, second < 60
            else { return nil }
            seconds += Double(hour * 3600 + minute * 60 + second)
            
            var index = 19
            if has(".", at: index) {
                index += 1
                // ISO8601DateFormatter reads milliseconds and drops the rest.
                var unit = 100, milliseconds = 0
                let start = index
                while let digit = number(index, 1) {
                    milliseconds += digit * unit
                    unit /= 10
                    index += 1
                }
                guard index > start else { return nil }
                seconds += Double(milliseconds) / 1000
            }
            if has("Z", at: index), text.count == index + 1 { return Date(timeIntervalSince1970: seconds) }
            guard
                has("+", at: index) || has("-", at: index), text.count == index + 6, has(":", at: index + 3),
                let hours = number(index + 1, 2), let minutes = number(index + 4, 2), hours < 24, minutes < 60
            else { return nil }
            let offset = Double(hours * 3600 + minutes * 60)
            return Date(timeIntervalSince1970: has("+", at: index) ? seconds - offset : seconds + offset)
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(date)
    }
    
    /// Equal dates have equal hashes, also if they are written differently.
    public func hash(into hasher: inout Hasher) { hasher.combine(date) }
    
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.date == rhs.date
    }
    
    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.date < rhs.date
    }
}


public struct OSVersion: Decodable, Hashable, CustomStringConvertible, Sendable {
    public var description: String {
        return "\(majorVersion).\(minorVersion).\(patchVersion)"
    }

    public var majorVersion: UInt
    public var minorVersion: UInt
    public var patchVersion: UInt

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let versionString = try container.decode(String.self)

        let components = versionString.split(separator: ".").compactMap { UInt($0) }

        self.majorVersion = components[safe: 0] ?? 0
        self.minorVersion = components[safe: 1] ?? 0
        self.patchVersion = components[safe: 2] ?? 0
    }
}
