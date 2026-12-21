import XCTest

/// Which of the Mac's addons are copied to the device and deleted from it (MacAddons), with made-up addons in a scratch folder.
final class MacAddonsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "sp-mac-addons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func put(_ path: String, _ text: String = "x", date: TimeInterval = 1_000_000) throws {
        let url = root.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: date)], ofItemAtPath: url.path)
    }

    /// The device's files after `folders` were copied to it.
    private func copied(_ folders: [MacAddons.Folder]) -> [String: MacAddons.Info] {
        folders.reduce(into: [:]) { all, f in for (path, info) in f.files { all["\(f.name)/\(path)"] = info } }
    }

    func testOnlyFoldersWoWLoads() throws {
        try put("Pawn/Pawn.toc")
        try put("Pawn/Libs/deep/a.lua")
        try put("EnhanceQoL/EnhanceQoL_Camelot.toc")
        try put("AddOns/Scrap/Scrap.toc")  // unpacked one level too deep
        try put("Manual/readme.txt")
        try put("Foo/Foobar.toc")  // another addon's name
        try put("Deep/Libs/Deep.toc")
        try put("Pack.zip")
        try put("elsewhere/Dev.toc")
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Dev"), withDestinationURL: root.appending(path: "elsewhere"))
        let folders = try XCTUnwrap(MacAddons.scan(root)).folders
        XCTAssertEqual(folders.map(\.name), ["EnhanceQoL", "Pawn"])
        XCTAssertEqual(folders.last?.files.keys.sorted(), ["Libs/deep/a.lua", "Pawn.toc"])
        XCTAssertNil(MacAddons.scan(root.appending(path: "none")))
    }

    func testCopiesWhatChangedAndLeavesTheRest() throws {
        for name in ["Pawn", "Scrap", "Questie", "SPMovie", "SPTouchBars"] {
            try put("\(name)/\(name).toc")
            try put("\(name)/main.lua")
        }
        func plan(_ device: [String: MacAddons.Info]) throws -> MacAddons.Plan {
            MacAddons.plan(try XCTUnwrap(MacAddons.scan(root)), onDevice: device, managed: ["questie"], copied: [])
        }
        let first = try plan([:]), before = try XCTUnwrap(MacAddons.scan(root)).folders
        XCTAssertEqual(first.copies.map(\.name), ["Pawn", "Scrap"])
        XCTAssertEqual(first.managed, ["Questie"])
        XCTAssertEqual(first.copied, ["Pawn", "Scrap"])

        let device = copied(before)
        XCTAssertTrue(try plan(device).copies.isEmpty)
        // The same size, another date: an update can change a digit.
        try put("Scrap/main.lua", "y", date: 2_000_000)
        XCTAssertEqual(try plan(device).copies.map(\.name), ["Scrap"])
        let after = try XCTUnwrap(MacAddons.scan(root)).folders
        XCTAssertNotEqual(MacAddons.signature(before), MacAddons.signature(after))
        XCTAssertEqual(MacAddons.signature(after), MacAddons.signature(try XCTUnwrap(MacAddons.scan(root)).folders))
    }

    /// Only a folder this Mac copied, gone from it and still on the device, is deleted there.
    func testDeletesOnlyWhatThisMacCopiedAndLost() throws {
        for name in ["Pawn", "Scrap", "Questie", "Dev", "ByHand", "SPMovie", "SPTouchBars", "Gone"] { try put("\(name)/\(name).toc") }
        var device = copied(try XCTUnwrap(MacAddons.scan(root)).folders)
        device["Gone/Gone.toc"] = nil  // deleted there already
        for name in ["Scrap", "Questie", "Dev", "ByHand", "SPMovie", "SPTouchBars", "Gone"] { try FileManager.default.removeItem(at: root.appending(path: name)) }
        // A developer's checkout in its place isn't a removed addon.
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Dev"), withDestinationURL: root.appending(path: "Pawn"))
        let mac = try XCTUnwrap(MacAddons.scan(root))
        let before = ["Pawn", "Scrap", "Questie", "Dev", "SPMovie", "SPTouchBars", "Gone"]
        let plan = MacAddons.plan(mac, onDevice: device, managed: ["questie"], copied: before)
        XCTAssertEqual(plan.deletions, ["Scrap"])
        XCTAssertTrue(plan.copies.isEmpty)
        XCTAssertEqual(plan.copied, ["Pawn", "Scrap"])  // Scrap until the launcher has deleted it

        device["Scrap/Scrap.toc"] = nil
        XCTAssertEqual(MacAddons.plan(mac, onDevice: device, managed: [], copied: plan.copied).copied, ["Pawn"])
        // Back on the Mac before the launcher ran: copied, not deleted.
        try put("Scrap/Scrap.toc")
        let back = MacAddons.plan(try XCTUnwrap(MacAddons.scan(root)), onDevice: device, managed: [], copied: plan.copied)
        XCTAssertEqual(back.deletions, [])
        XCTAssertEqual(back.copies.map(\.name), ["Scrap"])
    }

    func testManagedFolders() throws {
        let record = Data(#"{"addons": [{"id": "questie", "folders": ["Questie", "QuestieDB"]}]}"#.utf8)
        XCTAssertEqual(try MacAddons.managed(record: record), ["questie", "questiedb"])
    }

    /// The device's files by path under the game's AddOns, and nothing of another game's. With no game there,
    /// nil: an empty list would read as "copy everything" to a game that isn't installed.
    func testOnlyTheGamesOwnFilesOnTheDevice() {
        let info: MacAddons.Info = (1, Date(timeIntervalSince1970: 0))
        let documents = ["_forever_/Interface/AddOns/Pawn/Pawn.toc": info, "_forever_/WTF/Config.wtf": info,
                         "_retail_/Interface/AddOns/Scrap/Scrap.toc": info]
        XCTAssertEqual(MacAddons.onDevice(documents, .forever).map { Array($0.keys) }, ["Pawn/Pawn.toc"])
        XCTAssertNil(MacAddons.onDevice(documents, .classicEra))
        XCTAssertEqual(MacAddons.onDevice(["_classic_era_/.flavor.info": info], .classicEra)?.count, 0)
    }

    /// Every game copies from its own folder on the Mac to the same folder on the device, and only its AddOns.
    func testEachGameUsesItsOwnFolder() {
        let info: MacAddons.Info = (1, Date(timeIntervalSince1970: 0))
        let install = URL(fileURLWithPath: "/Applications/World of Warcraft")
        let expected: [Flavor: String] = [.classicEra: "_classic_era_", .anniversary: "_anniversary_", .classic: "_classic_",
                                          .retail: "_retail_", .forever: "_forever_"]
        XCTAssertEqual(Set(Flavor.allCases), Set(expected.keys))
        for flavor in Flavor.allCases {
            let folder = expected[flavor]!
            XCTAssertEqual(MacAddons.directory(flavor, in: install).path, "/Applications/World of Warcraft/\(folder)/Interface/AddOns")
            // Each game's own addons, and none of its settings or another game's addons.
            var documents = ["\(folder)/Interface/AddOns/Pawn/Pawn.toc": info, "\(folder)/WTF/Account/A/SavedVariables/Pawn.lua": info]
            for other in expected.values where other != folder { documents["\(other)/Interface/AddOns/Other/Other.toc"] = info }
            XCTAssertEqual(MacAddons.onDevice(documents, flavor).map { Array($0.keys) }, ["Pawn/Pawn.toc"], "\(flavor)")
        }
    }

    /// The background copy waits for an update to finish unpacking, then goes once.
    func testDueOnceChangedAndSettled() throws {
        var watch = MacAddons.Watch()
        XCTAssertFalse(watch.isDue(.forever, [], sent: nil))
        XCTAssertFalse(watch.isDue(.forever, [], sent: nil))  // nothing to copy, however settled

        try put("Pawn/Pawn.toc")
        let half = try XCTUnwrap(MacAddons.scan(root)).folders
        XCTAssertFalse(watch.isDue(.forever, half, sent: nil))
        try put("Pawn/main.lua")
        let whole = try XCTUnwrap(MacAddons.scan(root)).folders
        XCTAssertFalse(watch.isDue(.forever, whole, sent: nil))  // still changing
        XCTAssertFalse(watch.isDue(.retail, whole, sent: nil))  // each game on its own
        XCTAssertTrue(watch.isDue(.forever, whole, sent: nil))
        XCTAssertTrue(watch.isDue(.forever, whole, sent: MacAddons.signature(half)))
        XCTAssertFalse(watch.isDue(.forever, whole, sent: MacAddons.signature(whole)))
        // The last addon removed: a change too, once it's settled.
        XCTAssertFalse(watch.isDue(.forever, [], sent: MacAddons.signature(whole)))
        XCTAssertTrue(watch.isDue(.forever, [], sent: MacAddons.signature(whole)))
    }

    func testOutcomeText() {
        func title(_ outcome: MacAddons.Outcome) -> String { outcome.text(noun: "iPhone").title }
        XCTAssertEqual(title(.init()), "No addons on this Mac to copy")
        XCTAssertEqual(title(.init(found: 2)), "Addons are up to date")
        XCTAssertEqual(title(.init(found: 2, copied: 1)), "Copied 1 addon folder to the iPhone")
        XCTAssertEqual(title(.init(deleted: 2)), "Removing 2 addon folders from the iPhone")
        XCTAssertEqual(MacAddons.Outcome(found: 2, copied: 1, deleted: 1).text(noun: "iPhone").detail?.contains("1 folder you removed"), true)
        let missing = MacAddons.Outcome(found: 2, notOnDevice: [.forever])
        XCTAssertEqual(title(missing), "No addons copied")
        XCTAssertEqual(missing.text(noun: "iPhone").detail?.contains("Forever isn't on the iPhone yet"), true)
    }

    /// A record that can't be read stops the copy, rather than replace folders the device may own.
    func testUnreadableRecordThrows() {
        XCTAssertThrowsError(try MacAddons.managed(record: Data("{".utf8)))
        XCTAssertThrowsError(try MacAddons.managed(record: Data(#"{"addons": [{"id": "x"}]}"#.utf8)))
    }
}
