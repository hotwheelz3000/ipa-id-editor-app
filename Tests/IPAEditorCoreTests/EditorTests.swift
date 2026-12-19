import XCTest
import Foundation
import ZIPFoundation
@testable import IPAEditorCore

final class EditorTests: XCTestCase {
    func profileData(_ appID: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "UUID": UUID().uuidString,
            "Name": "Synthetic test profile",
            "ExpirationDate": Date().addingTimeInterval(86400),
            "Entitlements": [
                "application-identifier": appID,
                "com.apple.developer.kernel.increased-memory-limit": true,
                "com.apple.developer.kernel.extended-virtual-addressing": true
            ]
        ], format: .xml, options: 0)
    }
    func testExplicitProfile() throws {
        let p = try Profile.parse(data: profileData("TESTTEAM01.com.test.example"))
        XCTAssertEqual(p.bundlePattern, "com.test.example")
        XCTAssertTrue(p.authorizes("com.test.example"))
        XCTAssertFalse(p.authorizes("com.test.other"))
        XCTAssertTrue(p.increasedMemory)
        XCTAssertTrue(p.extendedAddressing)
    }
    func testWildcard() throws {
        let p = try Profile.parse(data: profileData("TESTTEAM01.com.test.*"))
        XCTAssertTrue(p.authorizes("com.test.app"))
        XCTAssertFalse(p.authorizes("com.test"))
        XCTAssertFalse(p.authorizes("com.testify.app"))
        XCTAssertTrue(Profile.validBundleID("com.test.app"))
        XCTAssertFalse(Profile.validBundleID("com.test..app"))
        XCTAssertFalse(Profile.validBundleID("com/test/app"))
    }
    func testInvalidProfile() {
        XCTAssertThrowsError(try Profile.parse(data: Data("Not a profile".utf8)))
    }
    func testArchiveEdit() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let stage = root.appendingPathComponent("stage")
        let app = stage.appendingPathComponent("Payload/Test.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        let original = root.appendingPathComponent("Test.ipa")
        let output = root.appendingPathComponent("Test-Edited.ipa")
        let p: [String: Any] = ["CFBundleIdentifier": "com.test.original", "CFBundleExecutable": "Test", "CFBundlePackageType": "APPL", "CFBundleVersion": "1"]
        try PropertyListSerialization.data(fromPropertyList: p, format: .binary, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        let exe = Data("synthetic executable".utf8)
        try exe.write(to: app.appendingPathComponent("Test"))
        try Data("resource".utf8).write(to: app.appendingPathComponent("resource.dat"))
        do {
            let archive = try Archive(url: original, accessMode: .create)
            for name in ["Info.plist", "Test", "resource.dat"] {
                try archive.addEntry(with: "Payload/Test.app/" + name, relativeTo: stage, compressionMethod: .deflate)
            }
        }
        let before = try Data(contentsOf: original)
        let profile = try Profile.parse(data: profileData("TESTTEAM01.com.test.new"))
        try IPAEditor.export(input: original, output: output, options: .init(bundleID: "com.test.new", enableFileSharing: true, profile: profile))
        let info = try IPAEditor.inspect(output, includeSignature: false)
        XCTAssertEqual(info.bundleID, "com.test.new")
        XCTAssertTrue(info.fileSharing)
        XCTAssertTrue(info.openInPlace)
        XCTAssertEqual(before, try Data(contentsOf: original))
        let zip = try Archive(url: output, accessMode: .read)
        var extracted = Data()
        _ = try zip.extract(try XCTUnwrap(zip["Payload/Test.app/Test"])) { extracted.append($0) }
        XCTAssertEqual(extracted, exe)
    }
}
