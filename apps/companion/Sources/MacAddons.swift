import CryptoKit
import Foundation

/// Copies the addons in this Mac's game install (World of Warcraft/_<flavor>_/Interface/AddOns) to the device,
/// so the ones an addon app on the Mac keeps up to date (CurseForge's, Wago's) are up to date there too.
/// CurseForge's API needs a key that can't be shared or shipped, so the device can't fetch those itself
/// (apps/client/spaddons.m); their own apps can, and this only moves what they installed.
/// A per-device choice (Device.copiesAddons), off at first: the Mac's copy of a folder replaces the device's.
/// Never touched: Slashplayed's own addons, and the folders the device's addon manager installed
/// (Library/spaddons-<flavor>.json), which it updates itself. Two owners would take turns undoing each other.
/// Only a folder this Mac copied is ever deleted there (Memory): one added by hand in Files isn't, even when it's
/// the same as the Mac's. A folder this Mac copied and then lost (the addon was removed here) is listed for the launcher to delete at
/// its next start (Library/spaddons-delete-<flavor>.txt, spaddons.m's sp_addons_delete_listed), as devicectl
/// can't. Its --remove-existing-content isn't a way to: it empties the destination's parent, so replacing
/// AddOns/Foo with it deleted AddOns/Bar (iPhone, Xcode 27.2, 2026-12-16). So a file an addon's update dropped
/// stays too; the new TOC doesn't load it.
enum MacAddons {
    typealias Info = (size: Int64, date: Date)

    /// One addon folder on the Mac, with its files by path relative to it.
    struct Folder {
        var name: String
        var url: URL
        var files: [String: Info]
    }

    /// Slashplayed's own, which its launcher places (spaddons.m's `ours`).
    static let ours: Set<String> = ["spmovie", "sphover", "spkeyboard"]

    static func directory(_ flavor: Flavor, in root: URL) -> URL {
        root.appending(path: "\(flavor.folder)/Interface/AddOns", directoryHint: .isDirectory)
    }

    /// What a game's AddOns folder on the Mac holds.
    struct Scan {
        /// The AddOns folder read, which says which install the addons are from (Memory.directory).
        var directory = ""
        /// The folders WoW would load, by name.
        var folders: [Folder] = []
        /// Everything there, lowercased: a folder that isn't loaded any more is still not a removed one.
        var names: Set<String> = []
        /// When anything there last changed.
        var changed = Date.distantPast

        /// Whether nothing has changed for `settleTime`, so an update still being unpacked isn't copied half
        /// done, nor a folder it's replacing taken for a removed one. A change dated later than now (the clock
        /// was set back) counts as settled, or it would hold every copy until then.
        func isSettled(at now: Date = Date()) -> Bool { !(0..<MacAddons.settleTime).contains(now.timeIntervalSince(changed)) }
    }

    static let settleTime: TimeInterval = 15

    /// Reads `directory`. Its folders are those holding a TOC named after them (Foo.toc, Foo_Mainline.toc);
    /// anything else there (a download, an AddOns folder unpacked inside AddOns) isn't copied, nor is a
    /// symlinked folder, an addon developer's checkout: devicectl would copy the link. AddOns itself can be a
    /// symlink. Nil when it can't be read (the game was uninstalled, or its drive is away), which says nothing
    /// about what was removed.
    static func scan(_ directory: URL) -> Scan? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        // Resolved: contentsOfDirectory fails on a symlink.
        let addons = directory.resolvingSymlinksInPath()
        guard let found = try? FileManager.default.contentsOfDirectory(at: addons, includingPropertiesForKeys: keys,
                                                                       options: .skipsHiddenFiles) else { return nil }
        var changed = changeDate(addons)
        let folders = found.compactMap { url -> Folder? in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isDirectory == true, v.isSymbolicLink != true else { return nil }
            let name = url.lastPathComponent, (files, date) = files(under: url)
            changed = max(changed, date)
            return files.keys.contains { isTOC($0, of: name) } ? Folder(name: name, url: url, files: files) : nil
        }
        return Scan(directory: directory.path, folders: folders.sorted { $0.name < $1.name },
                    names: Set(found.map { $0.lastPathComponent.lowercased() }), changed: changed)
    }

    /// When a file or folder last changed on this Mac: its inode's date, as an unzipped file's modification
    /// date can be the one it had in the zip.
    private static func changeDate(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.attributeModificationDateKey]))?.attributeModificationDate ?? .distantPast
    }

    /// Whether `path`, relative to the folder `name`, is a TOC WoW reads for it: Foo.toc, or one game's
    /// Foo_Mainline.toc (Foo-Mainline.toc). Not Foobar.toc.
    private static func isTOC(_ path: String, of name: String) -> Bool {
        let file = path.lowercased(), folder = name.lowercased()
        guard file.hasPrefix(folder), file.hasSuffix(".toc") else { return false }
        let rest = file.dropFirst(folder.count)
        return rest == ".toc" || (!rest.contains("/") && (rest.first == "_" || rest.first == "-"))
    }

    /// The files under `folder` by path relative to it, and when anything in it last changed.
    private static func files(under folder: URL) -> (files: [String: Info], changed: Date) {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey, .attributeModificationDateKey]
        var files: [String: Info] = [:], changed = changeDate(folder)
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return ([:], changed) }
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: keys) else { continue }
            changed = max(changed, v.attributeModificationDate ?? .distantPast)
            guard v.isRegularFile == true, let size = v.fileSize, let date = v.contentModificationDate else { continue }
            // By depth, not by dropping `folder`'s path: the enumerator can spell that another way (/private/var for /var).
            files[url.pathComponents.suffix(e.level).joined(separator: "/")] = (Int64(size), date)
        }
        return (files, changed)
    }

    /// The folders the device's addon manager installed, from its record's bytes. A record that can't be read
    /// throws: copying over folders it may own isn't safe to guess at.
    static func managed(record: Data) throws -> Set<String> {
        struct Record: Decodable {
            struct Addon: Decodable { var folders: [String] }
            var addons: [Addon]
        }
        return Set(try JSONDecoder().decode(Record.self, from: record).addons.flatMap(\.folders).map { $0.lowercased() })
    }

    /// What the companion remembers of a game's addons on a device, so it deletes only what it copied there.
    struct Memory: Equatable {
        /// The folders on the device that this Mac copied.
        var folders: [String] = []
        /// The ones of them in the list the launcher was last sent.
        var listed: [String] = []
        /// The Mac's AddOns folder they were copied from.
        var directory: String?

        /// The launcher has carried out its list (it deletes the list with the folders): a folder of that name
        /// on the device now was put there since, by hand, and isn't this Mac's.
        mutating func launcherRan() {
            folders.removeAll(where: listed.contains)
            listed = []
        }

        /// Another game install was picked: the addons it doesn't have weren't removed, so they stay on the device.
        mutating func use(_ mac: Scan) {
            if let directory, directory != mac.directory {
                folders.removeAll { !mac.names.contains($0.lowercased()) }
            }
            directory = mac.directory
        }
    }

    struct Plan {
        /// The folders to copy whole (devicectl skips their unchanged files).
        var copies: [Folder] = []
        /// The folders left to the device's addon manager.
        var managed: [String] = []
        /// The folders to delete on the device: this Mac copied them, and they're gone from it.
        var deletions: [String] = []
        /// The folders that are still this Mac's, before any of `copies` is made.
        var copied: [String] = []
    }

    /// What to do: copy each of the Mac's folders with a file the device is missing or has another size or
    /// date of, and delete the ones this Mac `copied` before that it no longer has. `onDevice` is the device's
    /// files by path relative to its AddOns.
    static func plan(_ mac: Scan, onDevice: [String: Info], managed: Set<String>, copied: [String]) -> Plan {
        var plan = Plan()
        for folder in mac.folders where !ours.contains(folder.name.lowercased()) {
            if managed.contains(folder.name.lowercased()) {
                plan.managed.append(folder.name)
                continue
            }
            // Not one that's there and up to date but wasn't copied from here: it was added by hand.
            if copied.contains(folder.name) { plan.copied.append(folder.name) }
            if folder.files.contains(where: { path, info in
                GameFiles.needsCopy(have: onDevice["\(folder.name)/\(path)"], source: info, sizeOnly: false)
            }) {
                plan.copies.append(folder)
            }
        }
        let there = Set(onDevice.keys.compactMap { $0.split(separator: "/").first.map(String.init) })
        plan.deletions = copied.filter {
            let name = $0.lowercased()
            return there.contains($0) && !mac.names.contains(name) && !managed.contains(name) && !ours.contains(name)
        }
        // Still this Mac's until the launcher has deleted them.
        plan.copied += plan.deletions
        return plan
    }

    /// Changes whenever a file in `folders` does: what the background check compares, so it asks the device
    /// nothing while the Mac's addons are the ones it last copied.
    static func signature(_ folders: [Folder]) -> String {
        var hash = SHA256()
        for folder in folders {
            for (path, info) in folder.files.sorted(by: { $0.key < $1.key }) {
                hash.update(data: Data("\(folder.name)/\(path)\0\(info.size)\0\(Int64(info.date.timeIntervalSince1970))\n".utf8))
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The device's addon files by path relative to `flavor`'s AddOns, from the files in its Documents; nil when
    /// it has nothing of that game yet, so there's nowhere to copy to.
    static func onDevice(_ documents: [String: Info], _ flavor: Flavor) -> [String: Info]? {
        let game = "\(flavor.folder)/", addons = game + "Interface/AddOns/"
        guard documents.keys.contains(where: { $0.hasPrefix(game) }) else { return nil }
        return documents.reduce(into: [:]) {
            if $1.key.hasPrefix(addons) { $0[String($1.key.dropFirst(addons.count))] = $1.value }
        }
    }

    /// Whether the background check (Pipeline.copyChangedAddons) copies what it found: it's settled, and differs
    /// from what was last sent (`sent`, a signature). No addons at all is a change only once some were sent.
    static func isDue(_ mac: Scan, sent: String?, at now: Date = Date()) -> Bool {
        mac.isSettled(at: now) && signature(mac.folders) != sent && !(mac.folders.isEmpty && sent == nil)
    }

    /// What sending one or more games' addons came to.
    struct Outcome: Equatable {
        /// Folders found on the Mac, how many of them were copied, and how many the device is to delete.
        var found = 0, copied = 0, deleted = 0
        /// The games with addons on the Mac that the device has nothing of yet.
        var notOnDevice: [Flavor] = []

        /// The files step's line for File > Copy Addons.
        func text(noun: String) -> (title: String, detail: String?) {
            var details: [String] = []
            if copied > 0 { details.append("They load the next time the game starts.") }
            if deleted > 0 {
                details.append("\(SetupStatus.count(deleted, "folder")) you removed on this Mac \(deleted == 1 ? "is" : "are") deleted the next time Slashplayed starts on the \(noun).")
            }
            if !notOnDevice.isEmpty {
                details.append("\(notOnDevice.map(\.name).joined(separator: " and ")) \(notOnDevice.count == 1 ? "isn't" : "aren't") on the \(noun) yet. "
                               + "Play it there once, then copy its addons.")
            }
            let title = if copied > 0 { "Copied \(SetupStatus.count(copied, "addon folder")) to the \(noun)" }
                else if deleted > 0 { "Removing \(SetupStatus.count(deleted, "addon folder")) from the \(noun)" }
                else if found == 0 { "No addons on this Mac to copy" }
                else if notOnDevice.isEmpty { "Addons are up to date" }
                else { "No addons copied" }
            return (title, details.isEmpty ? nil : details.joined(separator: "\n"))
        }
    }

    /// The device calls `send` makes, so the tests can stand in for the device.
    struct Link {
        var files: (_ directory: String, _ recursive: Bool) async throws -> [String: Info]
        var fetch: (_ source: String, _ destination: URL) async throws -> Void
        var copy: (_ source: URL, _ destination: String) async throws -> Void
    }

    /// Sends the Mac's addons to the device's `flavor`, as plan says, and returns the plan it carried out; nil
    /// when the device has nothing of that game yet (onDevice). `remember` is given the memory each time it
    /// changes: each folder just before it's copied, so a copy cut short neither forgets the one it was on nor
    /// claims the ones it didn't reach.
    static func send(_ mac: Scan, _ flavor: Flavor, over link: Link, memory: Memory,
                     remember: (Memory) -> Void) async throws -> Plan? {
        // All of Documents: listing an AddOns folder that isn't there fails as a dropped connection does.
        guard let onDevice = onDevice(try await link.files("Documents", true), flavor) else { return nil }
        let library = try await link.files("Library", false)
        let record = "spaddons-\(flavor.rawValue).json", list = "spaddons-delete-\(flavor.rawValue).txt"
        let scratch = FileManager.default.temporaryDirectory.appending(path: "sp-addons-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        var owned: Set<String> = []
        if library[record] != nil {
            try await link.fetch("Library/\(record)", scratch)
            owned = try managed(record: Data(contentsOf: scratch))
            try FileManager.default.removeItem(at: scratch)
        }
        var memory = memory
        if library[list] == nil { memory.launcherRan() }
        memory.use(mac)
        let plan = plan(mac, onDevice: onDevice, managed: owned, copied: memory.folders)
        memory.folders = plan.copied
        remember(memory)
        // Before the copies, and over any older list, so a folder the Mac has again isn't deleted once it's back.
        if !plan.deletions.isEmpty || library[list] != nil {
            try Data((plan.deletions.joined(separator: "\n") + "\n").utf8).write(to: scratch)
            try await link.copy(scratch, "Library/\(list)")
            memory.listed = plan.deletions
            remember(memory)
        }
        for folder in plan.copies {
            try Task.checkCancellation()
            if !memory.folders.contains(folder.name) {
                memory.folders.append(folder.name)
                remember(memory)
            }
            try await link.copy(folder.url, "Documents/\(flavor.folder)/Interface/AddOns/\(folder.name)")
        }
        return plan
    }
}

extension MacAddons.Link {
    init(_ device: Device) {
        self.init(files: { try await device.files(in: $0, recursive: $1) },
                  fetch: { try await device.fetch($0, to: $1) },
                  copy: { try await device.copy($0, to: $1) })
    }
}
