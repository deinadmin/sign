import XCTest
@testable import AltSourceKit

final class AppStoreTests: XCTestCase {
	private func app(_ fields: String) throws -> ASRepository.App {
		try JSONDecoder().decode(ASRepository.App.self, from: Data("{\(fields)}".utf8))
	}

	private func entry(_ name: String, _ developer: String, _ id: String) throws -> AppStoreEntry {
		let text = #"{"results":[{"kind":"software","trackName":"\#(name)","artistName":"\#(developer)","bundleId":"\#(id)"}]}"#
		return try XCTUnwrap(AppStore.decode(Data(text.utf8)).first)
	}

	// MARK: App Store

	func testDecode() throws {
		let text = #"""
		{"resultCount":3,"results":[
		{"kind":"mac-software","trackName":"Mac"},
		{"kind":"software"},
		{"kind":"software","trackName":"A","averageUserRating":4.5,"userRatingCount":12,"currentVersionReleaseDate":"2026-12-22T16:22:46Z",
		"screenshotUrls":["https://a.b/x.png/392x696bb.png"],"ipadScreenshotUrls":[]}]}
		"""#
		let found = try AppStore.decode(Data(text.utf8))
		XCTAssertEqual(found.map(\.name), ["A"])
		XCTAssertNotNil(found[0].updatedDate)
		XCTAssertEqual(found[0].screenshots(pad: true), [URL(string: "https://a.b/x.png/1600x1600bb.png")!])
	}

	func testSameApp() throws {
		let ppsspp = try app(#""name":"PPSSPP","developerName":"Henrik Rydgård","bundleIdentifier":"org.ppsspp.ppsspp""#)
		XCTAssertTrue(AppStore.isSame(try entry("PPSSPP - PSP emulator", "Henrik Rydgard", "x.y.z"), ppsspp))
		let retro = try app(#""name":"RetroArch","bundleIdentifier":"com.libretro.RetroArchiOS11""#)
		XCTAssertTrue(AppStore.isSame(try entry("RetroArch", "Someone", "com.libretro.dist.RetroArch"), retro))
	}

	func testCopiesAreNotTheSame() throws {
		let bird = try app(#""name":"Flappy Bird","developerName":"Brandon Plank Team","bundleIdentifier":"com.example.bird""#)
		XCTAssertFalse(AppStore.isSame(try entry("Flappy Bird", "Other Team", "com.example.flappy"), bird))
		XCTAssertFalse(AppStore.isSame(try entry("Flappy Birds", "Brandon Plank", "a.b.c"), bird))
		XCTAssertFalse(AppStore.isSame(try entry("Flappy Bird", "", "a.b.c"), try app(#""name":"Flappy Bird""#)))
	}

	func testSubtitle() throws {
		func subtitle(_ title: String, _ name: String?) throws -> String? { try entry(title, "", "a.b.c").subtitle(for: name) }
		XCTAssertEqual(try subtitle("App Name: The great slogan", "App Name"), "The great slogan")
		XCTAssertEqual(try subtitle("PPSSPP - PSP emulator", "ppsspp"), "PSP emulator")
		XCTAssertEqual(try subtitle("Pokémon – Catch: them all", "Pokemon"), "Catch: them all")
		XCTAssertEqual(try subtitle("YouTube: Watch", "YouTube Plus"), "Watch")
		XCTAssertEqual(try subtitle("Foo: Bar - Slogan", "Foo: Bar"), "Slogan")
		// Nothing to cut
		XCTAssertEqual(try subtitle("iSH Shell", "iSH"), "iSH Shell")
		XCTAssertEqual(try subtitle("Go: Learn", "Google"), "Go: Learn")
		XCTAssertEqual(try subtitle("X-Plane Mobile", "X"), "X-Plane Mobile")
		// Only the name
		XCTAssertNil(try subtitle("Instagram", "Instagram"))
		XCTAssertNil(try subtitle("PPSSPP - PSP emulator", "PPSSPP: PSP Emulator"))
		XCTAssertNil(try subtitle("App:", "App"))
	}

	// MARK: Screenshots of a source

	func testScreenshots() throws {
		let (a, b) = (URL(string: "https://a.b/1.png")!, URL(string: "https://a.b/2.png")!)
		let list = try app(#""screenshots":["https://a.b/1.png",{"imageURL":"https://a.b/2.png","width":1,"height":2}]"#)
		XCTAssertEqual(list.currentScreenshots(pad: false), [a, b])
		let both = try app(#""screenshots":{"iphone":["https://a.b/1.png"],"ipad":[{"imageURL":"https://a.b/2.png"}]}"#)
		XCTAssertEqual(both.currentScreenshots(pad: false), [a])
		XCTAssertEqual(both.currentScreenshots(pad: true), [b])
		XCTAssertEqual(try app(#""screenshots":{},"screenshotURLs":["https://a.b/1.png"]"#).currentScreenshots(pad: true), [a])
		XCTAssertEqual(try app(#""screenshots":"nothing""#).currentScreenshots(pad: false), [])
	}
}
