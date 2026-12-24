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
        for name in ["Pawn", "Scrap", "Questie", "SPMovie"] {
            try put("\(name)/\(name).toc")
            try put("\(name)/main.lua")
        }
        func plan(_ device: [String: MacAddons.Info]) throws -> MacAddons.Plan {
            MacAddons.plan(try XCTUnwrap(MacAddons.scan(root)), onDevice: device, managed: ["questie"], copied: [])
        }
        let first = try plan([:]), before = try XCTUnwrap(MacAddons.scan(root)).folders
        XCTAssertEqual(first.copies.map(\.name), ["Pawn", "Scrap"])
        XCTAssertEqual(first.managed, ["Questie"])
        XCTAssertEqual(first.copied, [])  // each only once it's copied (send)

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
        for name in ["Pawn", "Scrap", "Questie", "Dev", "ByHand", "SPMovie", "Gone"] { try put("\(name)/\(name).toc") }
        var device = copied(try XCTUnwrap(MacAddons.scan(root)).folders)
        device["Gone/Gone.toc"] = nil  // deleted there already
        for name in ["Scrap", "Questie", "Dev", "ByHand", "SPMovie", "Gone"] { try FileManager.default.removeItem(at: root.appending(path: name)) }
        // A developer's checkout in its place isn't a removed addon.
        try FileManager.default.createSymbolicLink(at: root.appending(path: "Dev"), withDestinationURL: root.appending(path: "Pawn"))
        let mac = try XCTUnwrap(MacAddons.scan(root))
        let before = ["Pawn", "Scrap", "Questie", "Dev", "SPMovie", "Gone"]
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
        try put("Pawn/Pawn.toc")
        let mac = try XCTUnwrap(MacAddons.scan(root))
        let later = mac.changed.addingTimeInterval(MacAddons.settleTime)
        XCTAssertFalse(MacAddons.isDue(mac, sent: nil, at: mac.changed.addingTimeInterval(1)))  // still changing
        XCTAssertTrue(MacAddons.isDue(mac, sent: nil, at: later))
        XCTAssertTrue(MacAddons.isDue(mac, sent: "another", at: later))
        XCTAssertFalse(MacAddons.isDue(mac, sent: MacAddons.signature(mac.folders), at: later))
        // No addons: a change only when some were sent.
        XCTAssertFalse(MacAddons.isDue(.init(), sent: nil))
        XCTAssertTrue(MacAddons.isDue(.init(), sent: MacAddons.signature(mac.folders)))
        // The clock set back since the change doesn't hold it.
        XCTAssertTrue(mac.isSettled(at: mac.changed.addingTimeInterval(-60)))
    }

    /// A change is seen whatever date the file has (put's are from 1970), and so is a folder taken away.
    func testChangedIsWhenItHappened() throws {
        let start = Date().addingTimeInterval(-1)
        try put("Pawn/Libs/a.lua")
        try put("Pawn/Pawn.toc")
        let before = try XCTUnwrap(MacAddons.scan(root)).changed
        XCTAssertGreaterThan(before, start)
        Thread.sleep(forTimeInterval: 0.05)
        try put("Pawn/Libs/a.lua", "y")
        let edited = try XCTUnwrap(MacAddons.scan(root)).changed
        XCTAssertGreaterThan(edited, before)
        Thread.sleep(forTimeInterval: 0.05)
        try FileManager.default.removeItem(at: root.appending(path: "Pawn"))
        XCTAssertGreaterThan(try XCTUnwrap(MacAddons.scan(root)).changed, edited)
    }

    /// AddOns itself can be a symlink, to a folder kept elsewhere.
    func testSymlinkedAddOns() throws {
        try put("elsewhere/Pawn/Libs/a.lua")
        try put("elsewhere/Pawn/Pawn.toc")
        let link = root.appending(path: "AddOns")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appending(path: "elsewhere"))
        let mac = try XCTUnwrap(MacAddons.scan(link))
        XCTAssertEqual(mac.folders.map(\.name), ["Pawn"])
        XCTAssertEqual(mac.folders.first?.files.keys.sorted(), ["Libs/a.lua", "Pawn.toc"])
    }

    // ---- sending, to a made-up device

    /// A device's app data in memory, with the launcher's part (deleting what's listed) as `launch`.
    private final class FakeDevice {
        struct Dropped: Error {}
        var files: [String: MacAddons.Info] = ["Documents/_retail_/.flavor.info": (1, .distantPast)]
        var record: Data?
        var list: [String]?
        /// Every copy's destination, and the one that fails.
        var copies: [String] = [], failing: String?
        var memory = MacAddons.Memory()
        static let listPath = "Library/spaddons-delete-retail.txt", recordPath = "Library/spaddons-retail.json"
        static let addons = "Documents/_retail_/Interface/AddOns/"

        var folders: Set<String> {
            Set(files.keys.filter { $0.hasPrefix(Self.addons) }.map { String($0.dropFirst(Self.addons.count).split(separator: "/")[0]) })
        }

        var link: MacAddons.Link {
            .init(files: { directory, _ in
                var all = self.files
                if self.record != nil { all[Self.recordPath] = (1, .distantPast) }
                if self.list != nil { all[Self.listPath] = (1, .distantPast) }
                return all.reduce(into: [:]) { if $1.key.hasPrefix(directory + "/") { $0[String($1.key.dropFirst(directory.count + 1))] = $1.value } }
            }, fetch: { source, destination in
                XCTAssertEqual(source, Self.recordPath)
                try XCTUnwrap(self.record).write(to: destination)
            }, copy: { source, destination in
                if destination == self.failing { throw Dropped() }
                self.copies.append(destination)
                if destination == Self.listPath {
                    self.list = try String(contentsOf: source, encoding: .utf8).split(separator: "\n").map(String.init)
                    return
                }
                let folder = try XCTUnwrap(MacAddons.scan(source.deletingLastPathComponent())?.folders.first { $0.name == source.lastPathComponent })
                for (path, info) in folder.files { self.files["\(destination)/\(path)"] = info }
            })
        }

        func add(_ folder: String, _ info: MacAddons.Info) { files["\(Self.addons)\(folder)/\(folder).toc"] = info }

        func launch() {
            for name in list ?? [] { files = files.filter { !$0.key.hasPrefix("\(Self.addons)\(name)/") } }
            list = nil
        }

        @discardableResult
        func send(_ directory: URL) async throws -> MacAddons.Plan? {
            try await MacAddons.send(try XCTUnwrap(MacAddons.scan(directory)), .retail, over: link, memory: memory) { self.memory = $0 }
        }
    }

    private func remove(_ name: String) throws { try FileManager.default.removeItem(at: root.appending(path: name)) }

    func testSendCopiesThenDeletesWhatWasRemoved() async throws {
        let device = FakeDevice()
        for name in ["Pawn", "Scrap", "Grid2"] { try put("\(name)/\(name).toc") }
        device.record = Data(#"{"addons": [{"id": "grid2", "folders": ["Grid2"]}]}"#.utf8)
        let first = try await device.send(root)
        XCTAssertEqual(first?.managed, ["Grid2"])
        XCTAssertEqual(device.copies, ["Pawn", "Scrap"].map { FakeDevice.addons + $0 })
        XCTAssertEqual(device.memory.folders, ["Pawn", "Scrap"])
        XCTAssertNil(device.list)

        try await device.send(root)
        XCTAssertEqual(device.copies.count, 2)  // nothing changed

        try remove("Scrap")
        try await device.send(root)
        XCTAssertEqual(device.list, ["Scrap"])
        device.launch()
        XCTAssertEqual(device.folders, ["Pawn"])
        try await device.send(root)
        XCTAssertEqual(device.memory.folders, ["Pawn"])
        XCTAssertNil(device.list)
    }

    /// Back on the Mac before the launcher ran: the list is replaced before the copy, so it isn't deleted.
    func testSendTakesBackADeletion() async throws {
        let device = FakeDevice()
        try put("Scrap/Scrap.toc")
        try await device.send(root)
        try remove("Scrap")
        try await device.send(root)
        XCTAssertEqual(device.list, ["Scrap"])
        try put("Scrap/Scrap.toc", "new")
        try await device.send(root)
        XCTAssertEqual(device.copies.suffix(2), [FakeDevice.listPath, FakeDevice.addons + "Scrap"])
        device.launch()
        XCTAssertEqual(device.folders, ["Scrap"])
        XCTAssertEqual(device.memory, .init(folders: ["Scrap"], directory: root.path))
    }

    /// An addon added by hand that's the same as the Mac's was never copied, so it's never deleted.
    func testSendLeavesWhatWasAddedByHand() async throws {
        let device = FakeDevice()
        try put("ByHand/ByHand.toc")
        device.add("ByHand", (1, Date(timeIntervalSince1970: 1_000_000)))
        device.add("Other", (1, .distantPast))
        try await device.send(root)
        XCTAssertEqual(device.copies, [])
        try remove("ByHand")
        try await device.send(root)
        XCTAssertNil(device.list)
        XCTAssertEqual(device.folders, ["ByHand", "Other"])
    }

    /// Added by hand after the launcher deleted this Mac's copy: the person's, whatever its name.
    func testSendLeavesWhatWasAddedByHandAfterADeletion() async throws {
        let device = FakeDevice()
        try put("Pawn/Pawn.toc")
        try await device.send(root)
        try remove("Pawn")
        try await device.send(root)
        // Not deleted yet, however often it's sent: still this Mac's.
        try await device.send(root)
        XCTAssertEqual(device.list, ["Pawn"])
        device.launch()
        device.add("Pawn", (9, Date()))
        try await device.send(root)
        XCTAssertNil(device.list)
        XCTAssertEqual(device.folders, ["Pawn"])
    }

    /// A copy cut short claims the folder it was on, which may be half there, and none it didn't reach.
    func testSendCutShort() async throws {
        let device = FakeDevice()
        for name in ["A", "B", "C"] { try put("\(name)/\(name).toc") }
        device.add("C", (9, .distantPast))
        device.failing = FakeDevice.addons + "B"
        do {
            try await device.send(root)
            XCTFail("the copy's error was lost")
        } catch is FakeDevice.Dropped {}
        XCTAssertEqual(device.memory.folders, ["A", "B"])
        for name in ["A", "B", "C"] { try remove(name) }
        device.failing = nil
        try await device.send(root)
        XCTAssertEqual(device.list, ["A"])  // B never arrived, and C was added by hand
    }

    /// Another game install picked: what it lacks wasn't removed, and what it has is still this Mac's.
    func testSendFromAnotherInstall() async throws {
        let device = FakeDevice()
        for path in ["one/Pawn/Pawn.toc", "one/Scrap/Scrap.toc", "two/Pawn/Pawn.toc"] { try put(path) }
        try await device.send(root.appending(path: "one"))
        try await device.send(root.appending(path: "two"))
        XCTAssertNil(device.list)
        XCTAssertEqual(device.memory.folders, ["Pawn"])
        try remove("two/Pawn")
        try await device.send(root.appending(path: "two"))
        XCTAssertEqual(device.list, ["Pawn"])
    }

    /// Nothing is sent to a game the device doesn't have, or past a record that can't be read.
    func testSendStopsBeforeCopying() async throws {
        try put("Pawn/Pawn.toc")
        let empty = FakeDevice()
        empty.files = [:]
        let plan = try await empty.send(root)
        XCTAssertNil(plan)
        let unreadable = FakeDevice()
        unreadable.record = Data("{".utf8)
        do {
            try await unreadable.send(root)
            XCTFail("copied past an unreadable record")
        } catch is DecodingError {}
        for device in [empty, unreadable] {
            XCTAssertEqual(device.copies, [])
            XCTAssertEqual(device.memory, .init())
        }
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
