import XCTest
@testable import AltSourceKit

final class UpdateTests: XCTestCase {
	private let one = URL(string: "https://one.example/apps.json")!, two = URL(string: "https://two.example/apps.json")!

	private func repository(_ apps: [(id: String, name: String, version: String)]) throws -> ASRepository {
		let apps = apps.map {
			#"{"bundleIdentifier":"\#($0.id)","name":"\#($0.name)","version":"\#($0.version)","downloadURL":"https://a.b/\#($0.version).ipa"}"#
		}
		return try JSONDecoder().decode(ASRepository.self, from: Data(#"{"name":"Test","apps":[\#(apps.joined(separator: ","))]}"#.utf8))
	}

	func testVersions() {
		for (new, old) in [("1.10", "1.9"), ("2", "1.9.9"), ("v1.2.1", "1.2"), ("434.0.0_3.3", "434.0.0_3.2"), ("1.0.0.1", "1.0")] {
			XCTAssertTrue(AppVersion.isNewer(new, than: old), "\(new) > \(old)")
			XCTAssertFalse(AppVersion.isNewer(old, than: new), "\(old) < \(new)")
		}
		for (a, b) in [("1.0", "1.0.0"), ("v1.2", "1.2"), ("434.0.0_3.2", "434.0.0"), ("1.0-beta", "1.0"), ("", "1.0"), ("latest", "1.0")] {
			XCTAssertFalse(AppVersion.isNewer(a, than: b), "\(a) \(b)")
			XCTAssertFalse(AppVersion.isNewer(b, than: a), "\(b) \(a)")
		}
	}

	func testFind() throws {
		let index = UpdateIndex([
			(one, try repository([("a", "App", "1.0"), ("a", "App", "1.2"), ("a", "App Plus", "3.0"), ("b", "Other", "9")])),
			(two, try repository([("a", "App", "2.0")])),
		], ids: ["a"])
		XCTAssertEqual(index.sources(of: "a"), [one, two])
		XCTAssertNil(index.find("b", name: nil, version: "1", source: nil))
		// Only from the source it comes from, and only the one with the same name.
		let match = try XCTUnwrap(index.find("a", name: "App", version: "1.0", source: one.sourceID))
		XCTAssertEqual([match.app.currentVersion, match.source.absoluteString, "\(match.isNewer)"], ["1.2", one.absoluteString, "true"])
		XCTAssertEqual(index.find("a", name: "App", version: "1.2", source: one.sourceID)?.isNewer, false)
		XCTAssertEqual(index.find("a", name: "Renamed", version: "1", source: nil)?.app.currentVersion, "3.0")
		XCTAssertNil(index.find("a", name: "App", version: "1", source: "gone"))
	}
}
