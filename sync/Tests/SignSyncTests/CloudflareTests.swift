import XCTest
@testable import SignCloud

/// Answers like the API of Cloudflare.
private final class FakeAPI: URLProtocol {
    nonisolated(unsafe) static var answers: [String: (Int, String)] = [:]
    nonisolated(unsafe) static var requests: [(String, String)] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: 4096), count > 0 { body += buffer[..<count] }
        }
        let name = request.httpMethod! + " " + request.url!.path.replacingOccurrences(of: "/client/v4/", with: "")
        Self.requests.append((name, String(decoding: body, as: UTF8.self)))
        let (status, text) = Self.answers[name] ?? (404, #"{"success":false,"errors":[{"code":10007,"message":"not found"}]}"#)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class CloudflareTests: XCTestCase {
    private var cloud: Cloudflare!
    private let account = Account(id: "acc", name: "Mine")

    override func setUp() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeAPI.self]
        cloud = Cloudflare(token: "t", session: URLSession(configuration: configuration))
        FakeAPI.requests = []
        FakeAPI.answers = [
            "GET accounts": (200, #"{"success":true,"result":[{"id":"acc","name":"Mine","type":"standard"}]}"#),
            "GET accounts/acc/workers/subdomain": (200, #"{"result":{"subdomain":"carl"}}"#),
            "GET accounts/acc/workers/scripts": (200, #"{"result":[]}"#),
            "PUT accounts/acc/workers/scripts/sign-sync-1": (200, #"{"result":{"id":"sign-sync-1"}}"#),
            "POST accounts/acc/workers/scripts/sign-sync-1/subdomain": (200, #"{"result":{"enabled":true}}"#),
        ]
    }

    func testFirstTime() async throws {
        let accounts = try await cloud.accounts()
        XCTAssertEqual(accounts, [account])
        let url = try await cloud.deploy(Data("export default {}".utf8), name: "sign-sync-1", admin: "abcd", to: account)
        XCTAssertEqual(url.absoluteString, "https://sign-sync-1.carl.workers.dev")
        let upload = FakeAPI.requests.first { $0.0.hasPrefix("PUT") }!.1
        XCTAssertTrue(upload.contains("new_sqlite_classes") && upload.contains("export default {}") && upload.contains("abcd"))
    }

    func testAgain() async throws {
        FakeAPI.answers["GET accounts/acc/workers/scripts"] = (200, #"{"result":[{"id":"sign-sync-1","migration_tag":"v1"}]}"#)
        _ = try await cloud.deploy(Data(), name: "sign-sync-1", admin: "abcd", to: account)
        XCTAssertFalse(FakeAPI.requests.first { $0.0.hasPrefix("PUT") }!.1.contains("migrations"))
    }

    func testNewAccount() async throws {
        FakeAPI.answers["GET accounts/acc/workers/subdomain"] = nil
        FakeAPI.answers["PUT accounts/acc/workers/subdomain"] = (200, #"{"result":{"subdomain":"sign-new"}}"#)
        let url = try await cloud.deploy(Data(), name: "sign-sync-1", admin: "abcd", to: account)
        XCTAssertEqual(url.host(), "sign-sync-1.sign-new.workers.dev")
    }

    func testProblem() async throws {
        FakeAPI.answers["PUT accounts/acc/workers/scripts/sign-sync-1"] = (403, #"{"errors":[{"code":10000,"message":"Authentication error"}]}"#)
        do {
            _ = try await cloud.deploy(Data(), name: "sign-sync-1", admin: "abcd", to: account)
            XCTFail("must fail")
        } catch { XCTAssertEqual(error.localizedDescription, "Cloudflare: Authentication error (10000)") }
        try await cloud.remove(name: "gone", from: account)  // already deleted is fine
    }

    /// The browser comes back with an answer. Only the right one counts.
    func testReturnFromTheBrowser() async throws {
        do {
            _ = try await Cloudflare.signIn(client: "test") { page in
                let items = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!
                let state = items.first { $0.name == "state" }!.value!
                XCTAssertEqual(items.first { $0.name == "code_challenge_method" }?.value, "S256")
                for query in ["code=x&state=wrong", "error=access_denied&state=" + state] {
                    let answer = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:47823/callback?" + query)!)
                    XCTAssertEqual((answer?.1 as? HTTPURLResponse)?.statusCode, query.hasPrefix("code") ? 404 : 200)
                }
            }
            XCTFail("was canceled")
        } catch is CancellationError {}
    }

    func testCancel() async throws {
        let task = Task { try await Cloudflare.signIn(client: "test") { _ in } }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        do { _ = try await task.value; XCTFail("was canceled") } catch is CancellationError {}
    }
}
