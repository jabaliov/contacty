import Foundation
import Observation

/// One thing that was done, with what is needed to take it back.
enum Deed: Codable, Sendable {
    case updated(id: String, before: Data, after: Data)
    case created(id: String)
    case deleted(id: String, card: Data, accountID: String)
    case groupMade(id: String)
    case groupRenamed(id: String, from: String, to: String)
    case groupGone(id: String, name: String, accountID: String)
    case joined(id: String, group: String)
    case left(id: String, group: String)
    case note(id: String, before: String, after: String)
    case poster(id: String, before: Poster?)

    /// Deeds of one kind that follow each other are taken back in one save.
    var kind: Int {
        switch self {
        case .updated: 0
        case .created: 1
        case .deleted: 2
        case .groupMade: 3
        case .groupRenamed: 4
        case .groupGone: 5
        case .joined: 6
        case .left: 7
        case .note: 8
        case .poster: 9
        }
    }
    var id: String {
        switch self {
        case .updated(let id, _, _), .created(let id), .deleted(let id, _, _), .groupMade(let id), .groupRenamed(let id, _, _), .groupGone(let id, _, _),
             .joined(let id, _), .left(let id, _), .note(let id, _, _), .poster(let id, _): id
        }
    }
    /// The group a card joined or left, or nothing.
    var group: String {
        switch self {
        case .joined(_, let g), .left(_, let g): g
        default: ""
        }
    }
    var joins: Bool { kind == 6 }
    var isGroup: Bool { (3...5).contains(kind) }
}

/// Collects the deeds of one action while it runs.
@MainActor final class Recorder {
    private(set) var deeds: [Deed] = []
    /// Work that outlives the action, such as reading the list again, must not add to it.
    private var closed = false
    nonisolated init() {}
    func add(_ list: [Deed]) { if !closed { deeds += list } }
    func close() -> [Deed] { closed = true; return deeds }
}

/// The changes that can be taken back, newest last. Kept on disk, so they are still there after the app is closed.
@MainActor @Observable final class History {
    struct Entry: Codable, Identifiable, Sendable {
        var id = UUID().uuidString
        let title: String
        var date = Date.now
        /// The cards it touched.
        let cards: [String]
    }
    private struct Index: Codable { var entries: [Entry] = []; var moved: [String: String] = [:] }

    private(set) var undo: [Entry] = []
    private(set) var redo: [Entry] = []
    /// A card or group that was deleted and brought back has a new identifier.
    @ObservationIgnored private var moved: [String: String] = [:]
    @ObservationIgnored private var memory: [String: [Deed]] = [:]
    @ObservationIgnored private let folder: URL?
    static let limit = 50, room = 400_000_000

    /// Without a folder the history lasts until the app is closed.
    init(folder: URL?) {
        self.folder = folder
        guard let folder, let data = try? Data(contentsOf: folder.appending(path: "index.plist")),
              let index = try? PropertyListDecoder().decode(Index.self, from: data) else { return }
        undo = index.entries.filter { FileManager.default.fileExists(atPath: file($0.id)!.path) }
        moved = index.moved
    }

    private func file(_ id: String) -> URL? { folder?.appending(path: id + ".plist") }
    func deeds(_ e: Entry) throws -> [Deed] {
        if let known = memory[e.id] { return known }
        guard let file = file(e.id), let data = try? Data(contentsOf: file) else { throw Failure(tr("The saved copy of this change could not be read.")) }
        return try PropertyListDecoder().decode([Deed].self, from: data)
    }

    func current(_ id: String) -> String {
        var id = id, seen = Set<String>()
        while let next = moved[id], seen.insert(id).inserted { id = next }
        return id
    }
    func move(_ old: String, to new: String) { moved[current(old)] = new }

    /// A new change. What was taken back before it can no longer be repeated.
    func add(_ title: String, _ deeds: [Deed]) {
        guard !deeds.isEmpty else { return }
        for e in redo { memory[e.id] = nil }
        redo = []
        undo.append(keep(title, deeds, onDisk: true))
        trim()
        write()
    }

    /// `e` was taken back or repeated, and `deeds` are what that did.
    func turn(_ e: Entry, _ deeds: [Deed], back: Bool) {
        memory[e.id] = nil
        if let file = file(e.id) { try? FileManager.default.removeItem(at: file) }
        if back {
            undo.removeAll { $0.id == e.id }
            if !deeds.isEmpty { redo.append(keep(e.title, deeds, onDisk: false)) }
        } else {
            redo.removeAll { $0.id == e.id }
            if !deeds.isEmpty { undo.append(keep(e.title, deeds, onDisk: true)) }
        }
        write()
    }

    private func keep(_ title: String, _ deeds: [Deed], onDisk: Bool) -> Entry {
        var seen = Set<String>()
        let e = Entry(title: title, cards: deeds.filter { !$0.isGroup }.map(\.id).filter { seen.insert($0).inserted })
        do {
            guard onDisk, let folder, let file = file(e.id) else { throw CocoaError(.fileNoSuchFile) }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
            try encoder.encode(deeds).write(to: file, options: .atomic)
        } catch { memory[e.id] = deeds }
        return e
    }

    private func trim() {
        func size(_ e: Entry) -> Int { file(e.id).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0 }
        var total = undo.reduce(0) { $0 + size($1) }
        while undo.count > 1, undo.count > Self.limit || total > Self.room {
            let old = undo.removeFirst()
            total -= size(old)
            memory[old.id] = nil
            if let file = file(old.id) { try? FileManager.default.removeItem(at: file) }
        }
    }

    private func write() {
        guard let folder else { return }
        let index = Index(entries: undo.filter { memory[$0.id] == nil }, moved: moved)
        try? PropertyListEncoder().encode(index).write(to: folder.appending(path: "index.plist"), options: .atomic)
    }
}
