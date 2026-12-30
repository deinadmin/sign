import Foundation

/// The things on this device.
public struct Snapshot: Sendable {
    public var items: [String: Item]
    /// Kinds that can be read right now. Nothing happens to the others.
    public var kinds: Set<Item.Kind>
    /// Is this still here, but cannot be opened? Then it was not deleted.
    public var isHidden: @Sendable (String) -> Bool

    public init(_ items: [Item], kinds: Set<Item.Kind> = Set(Item.Kind.allCases), isHidden: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.items = Dictionary(items.map { ($0.id, $0) }) { a, _ in a }
        (self.kinds, self.isHidden) = (kinds, isHidden)
    }
}

public enum Change: Sendable {
    case put(Item)
    case delete(String)
}

/// Where a device keeps its certificates and sources.
public protocol Place: Sendable {
    /// Another place means that missing things were not deleted.
    var name: String { get async }
    /// A cheap summary that changes with the content.
    func fingerprint() async -> String
    func snapshot() async throws -> Snapshot
    /// Returns what did not work. Must not mind things that are already there or already gone.
    func apply(_ changes: [Change]) async -> [String]
}

/// What this device remembers between two syncs. It holds no secrets.
public struct Journal: Codable, Sendable {
    struct Known: Codable { let digest: String; let stamp: Stamp }
    public let device: String
    var place = ""
    var stamps: [String: Stamp] = [:]
    var known: [String: Known] = [:]
    var fingerprint: String?
    var versions: [String: String] = [:]
    /// What the boxes say. Optional, so that files of older versions can still be read.
    var udids: [Mailbox.ID: String]?
    /// What was last written about installed apps, as a fingerprint.
    var apps: [Mailbox.ID: String]?

    public init() { device = UUID().uuidString }
}

public struct Report: Sendable {
    public var added = 0
    public var deleted = 0
    public var problems: [String] = []
    /// The other device deleted this many of the things here. Ask before following.
    public var question: Int?
    /// Boxes that the other side closed.
    public var closed: [Mailbox.ID] = []
    /// When the other side last looked.
    public var seen: [Mailbox.ID: Date] = [:]
    /// The UDIDs in the boxes that were opened.
    public var udids: [Mailbox.ID: String] = [:]
    /// What the other side wrote about installed apps, in the boxes that were opened.
    public var installed: [Mailbox.ID: [Installation]] = [:]
    public var sightings: [Mailbox.ID: Sighting] = [:]
    /// The pairing files in the boxes that were opened. They must not be logged or kept without protection.
    public var pairingFiles: [Mailbox.ID: Data] = [:]
}

public enum Deletions: Sendable { case ask, follow, keep }

public enum Sync {
    static let memory: Int64 = 90 * 24 * 60 * 60 * 1000

    /// Brings this device and all boxes to the same state. Usually this is one small request per box.
    /// The Mac tells the iPhones their UDIDs with `udids`, and what it found on them with `sightings`.
    /// The iPhone tells the Mac its apps with `installed`. A box keeps its pairing file until there is another one in `pairingFiles`.
    public static func run(
        _ journal: inout Journal, boxes: [Mailbox], role: Role, place: any Place,
        deletions: Deletions = .ask, thorough: Bool = false, udids: [Mailbox.ID: String] = [:],
        installed: [Installation]? = nil, sightings: [Mailbox.ID: Sighting] = [:],
        pairingFiles: [Mailbox.ID: Data] = [:]
    ) async throws -> Report {
        var report = Report()
        let name = await place.name
        if journal.place != name { (journal.place, journal.known, journal.fingerprint) = (name, [:], nil) }
        var full = thorough || deletions != .ask || !pairingFiles.isEmpty || boxes.contains { udids[$0.id] != nil && udids[$0.id] != journal.udids?[$0.id] }
        var apps: [Mailbox.ID: String] = [:]
        for box in boxes { apps[box.id] = installed?.contentDigest ?? sightings[box.id]?.contentDigest }
        full = full || apps.contains { journal.apps?[$0] != $1 }
        for _ in 0..<6 {
            // 1. What is in the boxes?
            let fingerprint = await place.fingerprint()
            full = full || fingerprint != journal.fingerprint
            var answers: [(box: Mailbox, answer: Mailbox.Answer)] = []
            for box in boxes where !report.closed.contains(box.id) {
                let version = journal.versions[box.id]
                guard let answer = try await read(box, role, version, &report) else { continue }
                if version == nil || answer.version != version { full = true }
                answers.append((box, answer))
            }
            guard full, !answers.isEmpty else { return report }
            var contents: [(box: Mailbox, document: Document, version: String?)] = []
            for (box, first) in answers {
                var answer = first
                if case .same = first.content {
                    guard let whole = try await read(box, role, nil, &report) else { continue }
                    answer = whole
                }
                if case .document(let document) = answer.content {
                    contents.append((box, document, answer.version))
                } else { contents.append((box, Document(), nil)) }
            }

            // 2. What is new here, and what is new there?
            let local = try await place.snapshot()
            var merged = Document()
            contents.forEach { merged.merge($0.document) }
            let wanted = merge(&merged, local, journal, deletions)

            // 3. Write the boxes. Start over if the other device was faster.
            var versions: [String: String] = [:], isLate = false
            for content in contents {
                merged.udid = udids[content.box.id] ?? content.document.udid
                merged.installed = installed ?? content.document.installed
                merged.sighting = sightings[content.box.id] ?? content.document.sighting
                merged.pairingFile = pairingFiles[content.box.id] ?? content.document.pairingFile
                report.udids[content.box.id] = merged.udid
                report.installed[content.box.id] = merged.installed
                report.sightings[content.box.id] = merged.sighting
                report.pairingFiles[content.box.id] = merged.pairingFile
                if content.document.stamps == merged.stamps, content.document.udid == merged.udid, content.version != nil,
                   content.document.installed == merged.installed, content.document.sighting == merged.sighting,
                   content.document.pairingFile == merged.pairingFile {
                    versions[content.box.id] = content.version
                } else if let version = try await content.box.put(merged, role, replacing: content.version) {
                    versions[content.box.id] = version
                } else { isLate = true }
            }
            if isLate { continue }

            // 4. Change this device.
            var changes = wanted
            if deletions == .ask, let count = tooMany(wanted, local) {
                report.question = count
                changes.removeAll { if case .delete = $0 { true } else { false } }
            }
            var after = local
            var fresh: String? = fingerprint
            if !changes.isEmpty {
                report.problems = await place.apply(changes)
                fresh = await place.fingerprint()
                after = try await place.snapshot()
            }

            // 5. Remember it. Whatever the user changed in the meantime still has to look new next time.
            var known: [String: Journal.Known] = [:]
            let touched = Set(changes.map(\.id))
            for (id, item) in after.items {
                if touched.contains(id), let stamp = merged.entries[id]?.stamp {
                    known[id] = .init(digest: item.digest, stamp: stamp)
                    if local.items[id] == nil { report.added += 1 }
                } else if let before = local.items[id], let stamp = merged.entries[id]?.stamp {
                    let waits = wanted.contains { $0.id == id }
                    known[id] = .init(digest: before.digest, stamp: waits ? journal.known[id]?.stamp ?? stamp : stamp)
                    if before.digest != item.digest { fresh = nil }
                } else { fresh = nil }
            }
            for id in local.items.keys where after.items[id] == nil {
                if touched.contains(id) { report.deleted += 1 } else {
                    known[id] = .init(digest: local.items[id]!.digest, stamp: merged.entries[id]!.stamp)
                    fresh = nil
                }
            }
            for (id, old) in journal.known where known[id] == nil && !touched.contains(id) {
                if local.isHidden(id) || !(Item.kind(of: id).map(local.kinds.contains) ?? false) { known[id] = old }
            }
            (journal.stamps, journal.known, journal.fingerprint, journal.versions) = (merged.stamps, known, fresh, versions)
            journal.udids = report.udids
            journal.apps = apps
            return report
        }
        throw SyncError(.server, "Too many devices write at the same time.")
    }

    /// Nil if the other side closed the box.
    private static func read(_ box: Mailbox, _ role: Role, _ version: String?, _ report: inout Report) async throws -> Mailbox.Answer? {
        do {
            let answer = try await box.get(role, version: version)
            report.seen[box.id] = answer.seen
            return answer
        } catch let error as SyncError where error.reason == .unpaired {
            report.closed.append(box.id)
            return nil
        }
    }

    /// Adds the changes of this device to `merged` and returns what this device lacks.
    static func merge(
        _ merged: inout Document, _ local: Snapshot, _ journal: Journal, _ deletions: Deletions, now: Date = Date()
    ) -> [Change] {
        // Never earlier than anything known, so a wrong clock cannot do harm.
        let clock = (Array(merged.stamps.values) + Array(journal.stamps.values)).map(\.time).max() ?? 0
        let time = max(Int64(now.timeIntervalSince1970 * 1000), clock + 1)
        let stamp = Stamp(time: time, device: journal.device)
        var own: Set<String> = []

        // A box may have lost its content.
        for (id, old) in journal.stamps where merged.entries[id].map({ $0.stamp < old }) ?? true {
            if old.deleted {
                merged.entries[id] = .init(stamp: old, item: nil)
            } else if let item = local.items[id] {
                merged.entries[id] = .init(stamp: old, item: item)
            }
        }
        for (id, item) in local.items {
            let isChanged = journal.known[id].map { $0.digest != item.digest } ?? (merged.entries[id]?.item == nil)
            let isKept = deletions == .keep && merged.entries[id]?.stamp.deleted == true
            if isChanged || isKept || merged.entries[id] == nil {
                merged.entries[id] = .init(stamp: stamp, item: item)
                own.insert(id)
            }
        }
        for id in journal.known.keys where local.items[id] == nil && merged.entries[id]?.stamp.deleted == false {
            guard let kind = Item.kind(of: id), local.kinds.contains(kind), !local.isHidden(id) else { continue }
            merged.entries[id] = .init(stamp: Stamp(time: time, device: journal.device, deleted: true), item: nil)
        }
        merged.entries = merged.entries.filter { !$1.stamp.deleted || $1.stamp.time > time - memory }

        var changes: [Change] = []
        for (id, entry) in merged.entries.sorted(by: { $0.key < $1.key }) where !own.contains(id) {
            guard let kind = Item.kind(of: id), local.kinds.contains(kind) else { continue }
            if let item = entry.item {
                guard item.id == id else { continue }
                if let here = local.items[id] {
                    if let known = journal.known[id], known.stamp != entry.stamp, here.digest != item.digest { changes.append(.put(item)) }
                } else { changes.append(.put(item)) }
            } else if local.items[id] != nil { changes.append(.delete(id)) }
        }
        return changes
    }

    /// More than half of a kind, and more than one or two.
    private static func tooMany(_ changes: [Change], _ local: Snapshot) -> Int? {
        let ids = changes.compactMap { if case .delete(let id) = $0 { id } else { nil } }
        let isAlarming = Item.Kind.allCases.contains { kind in
            let count = ids.filter { Item.kind(of: $0) == kind }.count
            return count > 2 && count * 2 > local.items.values.filter { $0.kind == kind }.count
        }
        return isAlarming ? ids.count : nil
    }
}

extension Change {
    var id: String {
        switch self {
        case .put(let item): item.id
        case .delete(let id): id
        }
    }
}
