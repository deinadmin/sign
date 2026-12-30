import CryptoKit
import XCTest
@testable import SignCloud
@testable import SignSync

/// A device that keeps its things in memory.
private actor Device: Place {
    var items: [String: Item] = [:]
    var name = "library"
    var refuses: Set<String> = []
    var kinds = Set(Item.Kind.allCases)
    var hidden: Set<String> = []
    private(set) var reads = 0

    init(_ items: Item...) { self.items = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }) }
    func fingerprint() -> String { items.map { $0.key + $0.value.digest }.sorted().joined() + "\(kinds.count)\(hidden.count)" }
    func snapshot() -> Snapshot {
        reads += 1
        let hidden = hidden
        return Snapshot(items.filter { kinds.contains($1.kind) && !hidden.contains($0) }.map(\.value), kinds: kinds) { hidden.contains($0) }
    }
    func apply(_ changes: [Change]) -> [String] {
        var problems: [String] = []
        for change in changes {
            switch change {
            case .put(let item): if refuses.contains(item.id) { problems.append(item.id) } else { items[item.id] = item }
            case .delete(let id): items[id] = nil
            }
        }
        return problems
    }
    func add(_ item: Item) { items[item.id] = item }
    func remove(_ item: Item) { items[item.id] = nil }
    func set(name: String? = nil, kinds: Set<Item.Kind>? = nil, hidden: Set<String>? = nil, refuses: Set<String>? = nil) {
        if let name { self.name = name }
        if let kinds { self.kinds = kinds }
        if let hidden { self.hidden = hidden }
        if let refuses { self.refuses = refuses }
    }
    var ids: Set<String> { Set(items.keys) }
}

private func source(_ name: String) -> Item { .source(.init(url: URL(string: "https://\(name).example/repo.json")!, name: name, identifier: nil, icon: nil)) }
private func certificate(_ name: String, label: String? = nil) -> Item {
    .certificate(.init(name: label, p12: Data(name.utf8), profile: Data((name + "profile").utf8), password: "pässword"))
}

final class PairingTests: XCTestCase {
    private let text = "https://abc.trycloudflare.com/tok-en/#1." + Data(repeating: 7, count: 32).base64URL

    func testLink() throws {
        let link = try XCTUnwrap(PairingLink(text))
        XCTAssertEqual(link.address.absoluteString, "https://abc.trycloudflare.com/tok-en/")
        var url = URLComponents(string: "sign://pair")!
        url.queryItems = [.init(name: "link", value: text)]
        XCTAssertEqual(PairingLink(deepLink: url.url!), link)
        for bad in [text.replacingOccurrences(of: "https", with: "http"), String(text.dropLast(3)), "https://a.b/#2." + text.suffix(43), "nonsense", ""] {
            XCTAssertNil(PairingLink(bad), bad)
        }
        XCTAssertNil(PairingLink(deepLink: URL(string: "sign://install/https://a.b")!))
    }

    func testHandshake() throws {
        let link = PairingLink(text)!
        let box = Mailbox(server: URL(string: "https://x.workers.dev")!, id: Mailbox.newID(), secret: Seal.random(32))
        let request = try PairingRequest(link, name: "Carl’s\niPhone")
        let guest = try XCTUnwrap(PairingGuest(link, body: request.body))
        XCTAssertEqual(guest.name, "Carl’siPhone")
        XCTAssertEqual(guest.code, request.code)
        XCTAssertNotEqual(try PairingRequest(link, name: "x").code, request.code)
        let answer = try guest.answer(.init(mac: "Mac", mailbox: box))
        XCTAssertEqual(try request.open(answer).mailbox, box)

        // Someone who photographed the code can neither read the answer nor use another code.
        XCTAssertThrowsError(try PairingRequest(link, name: "Thief").open(answer))
        let other = PairingLink("https://abc.trycloudflare.com/x/#1." + Data(repeating: 8, count: 32).base64URL)!
        XCTAssertNil(PairingGuest(other, body: request.body))
        XCTAssertNil(PairingGuest(link, body: Data("junk".utf8)))
    }

    func testBoxesDiffer() {
        let secret = Seal.random(32), server = URL(string: "https://x.workers.dev")!
        let a = Mailbox(server: server, id: Mailbox.newID(), secret: secret), b = Mailbox(server: server, id: Mailbox.newID(), secret: secret)
        XCTAssertNotEqual(a.key, b.key)
        XCTAssertNotEqual(a.token, b.token)
        XCTAssertEqual(a, Mailbox(server: server, id: a.id, secret: secret))
    }
}

final class MergeTests: XCTestCase {
    /// The same ID as `identity_id` in signcli/bridge.py.
    func testCertificateID() {
        XCTAssertEqual(certificate("a").id, "certificate:ca978112ca1bbdca-" + String(Data(SHA256.hash(data: Data("aprofile".utf8))).hex.prefix(16)))
    }

    /// A file from before the UDIDs. Without it the iPhone would have to be paired again.
    func testOldJournal() throws {
        let old = #"{"device":"D","place":"mac","stamps":{},"known":{},"versions":{"box":"1"}}"#
        XCTAssertEqual(try JSONDecoder().decode(Journal.self, from: Data(old.utf8)).versions, ["box": "1"])
        XCTAssertNil(try Document(Data(#"{"format":1,"entries":{}}"#.utf8)).udid)
    }

    func testClockNeverRunsBack() {
        var journal = Journal()
        let far = Int64(4_000_000_000_000)
        journal.stamps["source:x"] = Stamp(time: far, device: "b", deleted: true)
        var document = Document()
        _ = Sync.merge(&document, Snapshot([source("a")]), journal, .ask)
        XCTAssertEqual(document.entries[source("a").id]?.stamp.time, far + 1)
    }

    func testOldDeletionsAreForgotten() {
        var document = Document()
        document.entries["source:old"] = .init(stamp: Stamp(time: 1000, device: "b", deleted: true), item: nil)
        _ = Sync.merge(&document, Snapshot([source("a")]), Journal(), .ask)
        XCTAssertEqual(Array(document.entries.keys), [source("a").id])
    }

    func testNewerFormat() {
        XCTAssertThrowsError(try Document(Data(#"{"format":2,"stuff":1}"#.utf8))) { XCTAssertEqual(($0 as? SyncError)?.reason, .newer) }
    }
}

/// Needs the Worker: `make test-sync` starts it on this Mac.
final class InstalledTests: XCTestCase {
    private func app(_ id: String, _ version: String = "1", at time: Double) -> Installation {
        .init(id: id, name: id, version: version, date: Date(timeIntervalSince1970: time))
    }
    private func look(_ time: Double, _ apps: [Installation], _ listed: [Installation]) -> Sighting {
        .init(date: Date(timeIntervalSince1970: time), apps: apps, present: Set(apps.map(\.id)), listed: listed)
    }

    func testGone() {
        // An app that was installed after the Mac looked is not gone.
        XCTAssertEqual(look(10, [app("a", at: 0)], [app("a", at: 1), app("b", at: 2), app("c", at: 11)]).gone, ["b"])
    }

    func testNews() {
        let one = look(10, [app("a", at: 0)], [])
        XCTAssertFalse(one.isOutdated(by: look(20, [app("a", at: 5)], []), listed: []))
        XCTAssertTrue(one.isOutdated(by: look(20, [app("a", "2", at: 0)], []), listed: []))
        XCTAssertTrue(one.isOutdated(by: look(20, [], []), listed: []))
        let listed = [app("b", at: 5)], two = look(20, [app("a", at: 0)], listed)
        XCTAssertTrue(one.isOutdated(by: two, listed: listed))
        XCTAssertFalse(two.isOutdated(by: look(30, [app("a", at: 0)], listed), listed: listed))
        // Installed and deleted again.
        let again = [app("b", at: 25)]
        XCTAssertTrue(two.isOutdated(by: look(30, [app("a", at: 0)], again), listed: again))
    }

    func testSlots() {
        XCTAssertEqual([Slots.free([], for: .phone), Slots.free([0, 1], for: .phone), Slots.free([23], for: .mac)], [0, 2, 22])
        XCTAssertNil(Slots.free(Set(Slots.all), for: .mac))
        XCTAssertEqual(Slots.scheme(7), "signapp-07")
    }

    /// Files of older versions do not have the new parts.
    func testOldDocument() throws {
        let document = try Document(Data(#"{"format":1,"entries":{}}"#.utf8))
        XCTAssertNil(document.installed)
        XCTAssertNil(document.sighting)
        XCTAssertNil(document.pairingFile)
    }
}

final class MailboxTests: XCTestCase {
    private var server: URL!
    private let secret = Data(repeating: 1, count: 32)
    private var box: Mailbox!
    private var a = Journal(), b = Journal()
    private let mac = Device(), phone = Device()

    override func setUpWithError() throws {
        guard let text = ProcessInfo.processInfo.environment["SIGN_WORKER"], let url = URL(string: text) else { throw XCTSkip("SIGN_WORKER is not set") }
        server = url
        box = Mailbox(server: url, id: Mailbox.newID(), secret: secret)
    }

    @discardableResult private func syncMac(_ deletions: Deletions = .ask, _ boxes: [Mailbox]? = nil) async throws -> Report {
        try await Sync.run(&a, boxes: boxes ?? [box], role: .mac, place: mac, deletions: deletions)
    }
    @discardableResult private func syncPhone(_ deletions: Deletions = .ask) async throws -> Report {
        try await Sync.run(&b, boxes: [box], role: .phone, place: phone, deletions: deletions)
    }
    private func same(_ expected: Item..., line: UInt = #line) async {
        let (x, y) = (await mac.ids, await phone.ids)
        XCTAssertEqual(x, Set(expected.map(\.id)), "Mac", line: line)
        XCTAssertEqual(y, Set(expected.map(\.id)), "iPhone", line: line)
    }

    func testBothWays() async throws {
        await mac.add(certificate("m")); await mac.add(source("s"))
        await phone.add(certificate("p")); await phone.add(source("s"))
        try await syncMac(); let first = try await syncPhone(); try await syncMac()
        XCTAssertEqual(first.added, 1)
        await same(certificate("m"), certificate("p"), source("s"))
        // Bytes and password arrive unchanged.
        let arrived = await phone.items[certificate("m").id]
        XCTAssertEqual(arrived, certificate("m"))

        await phone.remove(certificate("m")); await mac.add(source("t"))
        try await syncPhone(); let second = try await syncMac(); try await syncPhone()
        XCTAssertEqual(second.deleted, 1)
        XCTAssertNotNil(second.seen[box.id])
        await same(certificate("p"), source("s"), source("t"))

        // Added again after it was deleted.
        await mac.add(certificate("m"))
        try await syncMac(); try await syncPhone()
        await same(certificate("m"), certificate("p"), source("s"), source("t"))
    }

    func testQuietWhenNothingChanged() async throws {
        await mac.add(certificate("m"))
        try await syncMac(); try await syncPhone(); try await syncMac(); try await syncPhone()
        let (version, reads) = (a.versions, await mac.reads)
        for _ in 0..<3 { try await syncMac(); try await syncPhone() }
        XCTAssertEqual(a.versions, version)
        let later = await mac.reads
        XCTAssertEqual(later, reads)
    }

    func testRename() async throws {
        await mac.add(certificate("m")); await phone.add(certificate("m", label: "Mine"))
        try await syncMac(); try await syncPhone(); try await syncMac()
        await phone.add(certificate("m", label: "Work"))
        try await syncPhone(); try await syncMac()
        let item = await mac.items[certificate("m").id]
        XCTAssertEqual(item, certificate("m", label: "Work"))
    }

    func testManyDeletionsAsk() async throws {
        for name in ["1", "2", "3", "4"] { await mac.add(certificate(name)) }
        try await syncMac(); try await syncPhone()
        for name in ["1", "2", "3"] { await phone.remove(certificate(name)) }
        try await syncPhone()
        let report = try await syncMac()
        XCTAssertEqual(report.question, 3)
        var count = await mac.ids.count
        XCTAssertEqual(count, 4)
        try await syncMac(.keep); try await syncPhone()
        await same(certificate("1"), certificate("2"), certificate("3"), certificate("4"))

        for name in ["1", "2", "3"] { await phone.remove(certificate(name)) }
        try await syncPhone(); try await syncMac(); try await syncMac(.follow)
        count = await mac.ids.count
        XCTAssertEqual(count, 1)
    }

    func testMissingIsNotDeleted() async throws {
        await mac.add(certificate("1")); await mac.add(source("s"))
        try await syncMac(); try await syncPhone()
        await mac.set(hidden: [certificate("1").id])  // the password is lost
        try await syncMac(); try await syncPhone()
        await same(certificate("1"), source("s"))
        await mac.set(kinds: [.certificate], hidden: [])  // sources.json is damaged
        try await syncMac(); try await syncPhone()
        await same(certificate("1"), source("s"))
        await mac.set(name: "other library", kinds: Set(Item.Kind.allCases))
        await mac.remove(certificate("1")); await mac.remove(source("s"))
        try await syncMac(); try await syncPhone()
        await same(certificate("1"), source("s"))
    }

    func testRefusedItemStays() async throws {
        await mac.add(certificate("1"))
        await phone.set(refuses: [certificate("1").id])
        try await syncMac()
        let report = try await syncPhone()
        XCTAssertEqual(report.problems.count, 1)
        try await syncPhone(); try await syncMac()
        let ids = await mac.ids
        XCTAssertEqual(ids, [certificate("1").id])
    }

    func testTwoPhonesAndUnpair() async throws {
        let second = Mailbox(server: server, id: Mailbox.newID(), secret: secret), ipad = Device(source("ipad"))
        var c = Journal()
        await phone.add(source("phone"))
        try await syncPhone()
        _ = try await Sync.run(&c, boxes: [second], role: .phone, place: ipad)
        try await syncMac(.ask, [box, second]); try await syncPhone()
        _ = try await Sync.run(&c, boxes: [second], role: .phone, place: ipad)
        await same(source("phone"), source("ipad"))
        var ids = await ipad.ids
        XCTAssertEqual(ids.count, 2)

        // Only one of the boxes has news. The other one gets it too.
        await ipad.add(source("new"))
        _ = try await Sync.run(&c, boxes: [second], role: .phone, place: ipad)
        try await syncMac(.ask, [box, second]); try await syncPhone()
        ids = await phone.ids
        XCTAssertEqual(ids.count, 3)

        try await second.close(.mac)
        let report = try await Sync.run(&c, boxes: [second], role: .phone, place: ipad)
        XCTAssertEqual(report.closed, [second.id])
        ids = await ipad.ids
        XCTAssertEqual(ids.count, 3)
        let still = try await syncMac(.ask, [box, second])
        XCTAssertEqual(still.closed, [second.id])
    }

    private static func run(_ journal: Journal, _ box: Mailbox, _ role: Role, _ place: Device) async throws -> Journal {
        var journal = journal
        _ = try await Sync.run(&journal, boxes: [box], role: role, place: place)
        return journal
    }

    func testUDID() async throws {
        let second = Mailbox(server: server, id: Mailbox.newID(), secret: secret)
        await mac.add(source("s"))
        try await syncMac(.ask, [box, second])
        var report = try await syncPhone()
        XCTAssertNil(report.udids[box.id])
        // The Mac learns it later. Every iPhone only gets its own.
        let udids = [box.id: "A", second.id: "B"]
        _ = try await Sync.run(&a, boxes: [box, second], role: .mac, place: mac, udids: udids)
        report = try await syncPhone()
        XCTAssertEqual(report.udids, [box.id: "A"])
        // Then it is quiet again.
        let version = a.versions
        _ = try await Sync.run(&a, boxes: [box, second], role: .mac, place: mac, udids: udids)
        XCTAssertEqual(a.versions, version)
        // It stays when the iPhone writes, and when the Mac does not know it at the moment.
        await phone.add(source("p"))
        try await syncPhone(); try await syncMac(.ask, [box, second])
        await mac.add(source("m"))
        try await syncMac(.ask, [box, second])
        report = try await syncPhone()
        XCTAssertEqual(report.udids, [box.id: "A"])
    }

    func testInstalledApps() async throws {
        let second = Mailbox(server: server, id: Mailbox.newID(), secret: secret), day = Date(timeIntervalSince1970: 1_800_000_000.123)
        let app = Installation(id: "a.b", name: "A", version: "1", date: day, mark: .init(id: "a", source: "s", slot: 3), choice: "")
        let seen = Sighting(date: day, apps: [app], gone: ["x"])
        await mac.add(source("s"))
        func syncApps(_ sightings: [Mailbox.ID: Sighting]) async throws -> Report {
            try await Sync.run(&a, boxes: [box, second], role: .mac, place: mac, sightings: sightings)
        }
        _ = try await syncApps([:])
        var report = try await Sync.run(&b, boxes: [box], role: .phone, place: phone, installed: [app])
        XCTAssertNil(report.sightings[box.id])
        // Every box only has the apps of its own iPhone.
        report = try await syncApps([box.id: seen])
        XCTAssertEqual(report.installed, [box.id: [app]])
        report = try await Sync.run(&b, boxes: [box], role: .phone, place: phone, installed: [app])
        XCTAssertEqual(report.sightings, [box.id: seen])
        // Then it is quiet.
        let versions = a.versions
        _ = try await syncApps([box.id: seen])
        _ = try await Sync.run(&b, boxes: [box], role: .phone, place: phone, installed: [app])
        _ = try await syncApps([box.id: seen])
        XCTAssertEqual(a.versions, versions)
        // An empty list is news as well, and both stay when the other one writes.
        _ = try await Sync.run(&b, boxes: [box], role: .phone, place: phone, installed: [])
        await mac.add(source("m"))
        report = try await syncApps([:])
        XCTAssertEqual(report.installed, [box.id: []])
        XCTAssertEqual(report.sightings, [box.id: seen])
    }

    /// The pairing file only gets to the iPhone it belongs to, and stays there when the Mac no longer has it.
    func testPairingFile() async throws {
        let second = Mailbox(server: server, id: Mailbox.newID(), secret: secret), file = Data("secret".utf8)
        await mac.add(source("s"))
        _ = try await Sync.run(&a, boxes: [box, second], role: .mac, place: mac)
        var report = try await Sync.run(&b, boxes: [box], role: .phone, place: phone)
        XCTAssertEqual(report.pairingFiles, [:])
        report = try await Sync.run(&a, boxes: [box, second], role: .mac, place: mac, pairingFiles: [box.id: file])
        XCTAssertEqual(report.pairingFiles, [box.id: file])
        await phone.add(source("p"))
        report = try await Sync.run(&b, boxes: [box], role: .phone, place: phone)
        XCTAssertEqual(report.pairingFiles, [box.id: file])
        report = try await Sync.run(&a, boxes: [box, second], role: .mac, place: mac)
        XCTAssertEqual(report.pairingFiles, [box.id: file])
        // It is not in the file a device keeps.
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(b), as: UTF8.self).contains(file.base64EncodedString()))
    }

    func testBothAtOnce() async throws {
        try await syncMac(); try await syncPhone()
        for n in 0..<4 {
            await mac.add(source("m\(n)")); await phone.add(source("p\(n)"))
            let (box, mac, phone, x, y) = (box!, mac, phone, a, b)
            async let one = Self.run(x, box, .mac, mac)
            async let two = Self.run(y, box, .phone, phone)
            (a, b) = try await (one, two)
        }
        try await syncMac(); try await syncPhone(); try await syncMac()
        let (x, y) = (await mac.ids, await phone.ids)
        XCTAssertEqual(x.count, 8)
        XCTAssertEqual(x, y)
    }

    func testBigContent() async throws {
        await mac.add(.certificate(.init(name: nil, p12: Seal.random(3_500_000), profile: Data("p".utf8), password: "")))
        try await syncMac(); try await syncPhone()
        let (x, y) = (await mac.items, await phone.items)
        XCTAssertEqual(x, y)
    }

    func testStrangers() async throws {
        func status(_ method: String, _ path: String, token: String? = nil, _ headers: [String: String] = [:], body: Data? = nil) async throws -> Int {
            var request = URLRequest(url: server.appendingPathComponent(path))
            (request.httpMethod, request.httpBody, request.allHTTPHeaderFields) = (method, body, headers)
            if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            return (try await URLSession.shared.data(for: request).1 as! HTTPURLResponse).statusCode
        }
        let other = Mailbox(server: server, id: Mailbox.newID(), secret: secret)
        let results = [
            try await status("GET", box.id), try await status("GET", box.id, token: "zz"),
            try await status("GET", box.id, token: other.token), try await status("DELETE", box.id, token: String(repeating: "0", count: 64)),
            try await status("GET", "admin", token: box.token),
        ]
        XCTAssertEqual(results, [404, 404, 404, 404, 404])
        let allowed = [
            try await status("PUT", box.id, token: box.token, body: Data([1])),  // without If-Match
            try await status("PUT", box.id, token: box.token, ["If-Match": "none"], body: Data()),
            try await status("PUT", box.id, token: box.token, ["If-Match": "none"], body: Data(count: 25 * 1024 * 1024)),
            try await status("POST", box.id, token: box.token),
            try await status("PUT", box.id, token: box.token, ["If-Match": "none"], body: Data([1])),
        ]
        XCTAssertEqual(allowed, [412, 400, 413, 405, 200])
        // The content is not something Sign wrote.
        do { try await syncMac(); XCTFail("must not accept this") } catch { XCTAssertEqual((error as? SyncError)?.reason, .damaged) }
    }

    func testSealedOnTheServer() async throws {
        await mac.add(certificate("m"))
        try await syncMac()
        var request = URLRequest(url: server.appendingPathComponent(box.id))
        request.setValue("Bearer " + box.token, forHTTPHeaderField: "Authorization")
        let (data, _) = try await URLSession.shared.data(for: request)
        XCTAssertFalse(data.isEmpty)
        XCTAssertNil(data.range(of: Data("format".utf8)))
        XCTAssertThrowsError(try Seal.open(data, box.key, "document", bound: Data("other".utf8)))
    }

    func testOffline() async throws {
        let away = Mailbox(server: URL(string: "http://127.0.0.1:9")!, id: box.id, secret: secret)
        await mac.add(source("s"))
        do { try await syncMac(.ask, [away]); XCTFail("no server") } catch { XCTAssertEqual((error as? SyncError)?.reason, .offline) }
        try await syncMac(); try await syncPhone()
        await same(source("s"))
    }
}
