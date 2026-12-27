import XCTest
@testable import AltSourceKit

final class RepositoryTests: XCTestCase {
	private func decode(_ apps: String) throws -> ASRepository {
		try JSONDecoder().decode(ASRepository.self, from: Data(#"{"name":"Test","apps":[\#(apps)]}"#.utf8))
	}

	private func app(_ id: String, _ version: String) -> String {
		#"{"bundleIdentifier":"\#(id)","name":"\#(id)","version":"\#(version)","downloadURL":"https://a.b/\#(id)-\#(version).ipa"}"#
	}

	// MARK: Identity

	func testLoadedAgainIsEqual() throws {
		let text = app("a", "1") + "," + app("b", "1")
		XCTAssertEqual(try decode(text), try decode(text))
	}

	func testUpdateKeepsKey() throws {
		let old = try decode(app("a", "1")).apps[0], new = try decode(app("a", "2")).apps[0]
		XCTAssertEqual(old.key, new.key)
		XCTAssertNotEqual(old, new)
	}

	func testNewVersionInFrontKeepsTheOtherKeys() throws {
		let old = try decode([app("a", "2"), app("a", "1")].joined(separator: ",")).apps
		let new = try decode([app("a", "3"), app("a", "2"), app("a", "1")].joined(separator: ",")).apps
		XCTAssertEqual(old, Array(new.dropFirst()))
	}

	func testKeysAreUnique() throws {
		let apps = try decode([app("a", "1"), app("a", "1"), "{}", "{}"].joined(separator: ",")).apps
		XCTAssertEqual(Set(apps.map(\.key)).count, 4)
	}

	// MARK: Dates

	func testQuickDatesMatchTheFormatters() throws {
		let day = DateFormatter()
		(day.dateFormat, day.locale, day.timeZone) = ("yyyy-MM-dd", Locale(identifier: "en_US_POSIX"), TimeZone(secondsFromGMT: 0))
		for number in stride(from: -25_000, to: 50_000, by: 7) {
			let date = Date(timeIntervalSince1970: Double(number) * 86_400)
			XCTAssertEqual(DateParsed.quickDate(day.string(from: date)), date)
		}
		let iso = ISO8601DateFormatter(), fractions = ISO8601DateFormatter()
		fractions.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
		for text in ["2026-12-27T17:48:46Z", "2024-02-29T23:59:59+05:30", "2025-02-22T21:37:29-05:00"] {
			XCTAssertEqual(DateParsed.quickDate(text), try XCTUnwrap(iso.date(from: text)), text)
		}
		for text in ["2026-10-05T23:09:23.655Z", "2026-10-05T23:09:23.655791+00:00", "2026-10-05T23:09:23.5Z"] {
			let expected = try XCTUnwrap(fractions.date(from: text)), date = try XCTUnwrap(DateParsed.quickDate(text))
			XCTAssertEqual(date.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.0001, text)
		}
	}

	func testOtherDatesAreLeftToTheFormatters() {
		for text in ["", "2025-02-29", "2025-13-01", "2025-1-1", "2025-01-01T10:00", "2025-01-01 10:00:00", "1699999999", "2025-01-01T10:00:00", "2025-01-01T10:00:00.Z"] {
			XCTAssertNil(DateParsed.quickDate(text), text)
		}
	}

	// MARK: Store

	private let url = URL(string: "https://store.test/apps.json")!

	@MainActor private func makeStore(_ folder: URL) -> RepositoryStore {
		let configuration = URLSessionConfiguration.ephemeral
		configuration.protocolClasses = [Server.self]
		return RepositoryStore(folder: folder, session: URLSession(configuration: configuration))
	}

	private func makeFolder() -> URL {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
		addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
		return folder
	}

	private func body(_ apps: String...) -> Data { Data(#"{"apps":[\#(apps.joined(separator: ","))]}"#.utf8) }

	@MainActor func testAppsSurviveRestartAndErrors() async {
		let folder = makeFolder()
		Server.set(body(app("a", "1")), etag: "1")
		let first = makeStore(folder)
		await first.load([url])
		XCTAssertEqual(first.repositories[url]?.apps.count, 1)
		XCTAssertEqual(Server.requests.count, 1)

		// Another start: from the disk, and too early to ask again.
		let second = makeStore(folder)
		await second.load([url])
		XCTAssertEqual(second.repositories[url], first.repositories[url])
		XCTAssertEqual(Server.requests.count, 1)

		Server.set(Data(), etag: nil, status: 500)
		await second.refresh([url])
		XCTAssertNotNil(second.problems[url])
		XCTAssertEqual(second.repositories[url]?.apps.count, 1)
		Server.set(Data("<html>".utf8), etag: nil)
		await second.refresh([url])
		XCTAssertNotNil(second.problems[url])
		XCTAssertEqual(second.repositories[url]?.apps.count, 1)
	}

	@MainActor func testOnlyChangesAreLoaded() async {
		let store = makeStore(makeFolder())
		Server.set(body(app("a", "1")), etag: "1")
		await store.refresh([url])
		XCTAssertNil(Server.requests.last?.value(forHTTPHeaderField: "If-None-Match"))
		await store.refresh([url])  // 304
		XCTAssertEqual(Server.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "1")
		XCTAssertNil(store.problems[url])
		Server.set(body(app("a", "2"), app("b", "1")), etag: "2")
		await store.refresh([url])
		XCTAssertEqual(store.repositories[url]?.apps.map(\.version), ["2", "1"])
	}

	@MainActor func testOneRequestForManyAndNoneIsCancelled() async {
		let store = makeStore(makeFolder())
		Server.set(body(app("a", "1")), etag: "1")
		let view = Task { await store.load([url]) }
		view.cancel()
		async let a: Void = store.refresh([url])
		async let b: Void = store.refresh([url])
		_ = await (a, b, view.value)
		XCTAssertEqual(Server.requests.count, 1)
		XCTAssertNotNil(store.repositories[url])
		XCTAssertFalse(store.isLoading)
	}

	@MainActor func testRemovedSourceIsGone() async throws {
		let folder = makeFolder(), store = makeStore(folder)
		Server.set(body(app("a", "1")), etag: "1")
		try await store.add(url)
		XCTAssertGreaterThan(store.size, 0)
		store.removeAll()
		XCTAssertNil(store.repositories[url])
		XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
	}
}

/// Answers instead of the network, like a server that knows ETags.
private final class Server: URLProtocol {
	nonisolated(unsafe) static var data = Data()
	nonisolated(unsafe) static var etag: String?
	nonisolated(unsafe) static var status = 200
	nonisolated(unsafe) static var requests: [URLRequest] = []

	/// Forgets the requests when the status is fine and the source is a new one.
	static func set(_ data: Data, etag: String?, status: Int = 200) {
		if etag == "1" { requests = [] }
		(self.data, self.etag, self.status) = (data, etag, status)
	}

	override class func canInit(with request: URLRequest) -> Bool { true }
	override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
	override func stopLoading() {}

	override func startLoading() {
		Self.requests.append(request)
		let isSame = Self.etag != nil && request.value(forHTTPHeaderField: "If-None-Match") == Self.etag
		let response = HTTPURLResponse(
			url: request.url!, statusCode: isSame ? 304 : Self.status, httpVersion: nil,
			headerFields: Self.etag.map { ["ETag": $0] } ?? [:]
		)!
		client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
		client?.urlProtocol(self, didLoad: isSame ? Data() : Self.data)
		client?.urlProtocolDidFinishLoading(self)
	}
}
