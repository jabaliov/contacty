import AppKit
import Contacts
import Observation

/// App state. Every change goes through the backend, then the list is read back from it.
@MainActor @Observable final class Book {
    let backend: any Backend
    private(set) var access: Access
    private(set) var data = Snapshot()
    private(set) var companies: [Company] = []
    private(set) var companyTree: [CompanyKind] = []
    private(set) var prefixes: [Company] = []
    /// Values of each facet in use, for the filter menu.
    private(set) var facetValues: [Facet: [Company]] = [:]
    private var found: [Issue] = []
    private var ignored: Set<String> { didSet { defaults.set(Array(ignored), forKey: "ignoredIssues") } }
    var issues: [Issue] { found.filter { !ignored.contains($0.id) } }
    var ignoredCount: Int { found.count { ignored.contains($0.id) } }
    private(set) var loaded = false
    /// Changes whenever `data` does; lets views cache sorted lists.
    private(set) var version = 0
    private(set) var busy = false
    /// Contacts that have a poster.
    private(set) var posters = Set<String>()
    /// Changes whenever a poster may have changed.
    var posterVersion = 0
    var message: String?

    /// Set while a tool is at work, so its errors go back to it instead of appearing in the window.
    final class Report: @unchecked Sendable { var text: String?; var failed = false }
    @TaskLocal static var report: Report?
    func tell(_ text: String, failed: Bool = false) {
        guard let report = Self.report else { message = text; return }
        report.text = text
        report.failed = report.failed || failed
    }

    /// What can be taken back and repeated. Undo.swift carries it out.
    let history: History
    @TaskLocal static var recorder: Recorder?
    func record(_ deeds: [Deed]) { Self.recorder?.add(deeds) }
    /// Changes when a change was taken back or repeated, so an open form reads its card again.
    var travels = 0

    private let backupFolder: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var recent: [(time: Date, change: Change)] = []
    @ObservationIgnored private let photos = NSCache<NSString, NSImage>()

    init(_ backend: any Backend, backupFolder: URL? = nil, historyFolder: URL? = nil, defaults: UserDefaults = .standard) {
        // Sample data and tests give their own backup folder, and their history lasts until they are closed.
        history = History(folder: historyFolder
            ?? (backupFolder == nil ? URL.applicationSupportDirectory.appending(path: "Contacty/Undo", directoryHint: .isDirectory) : nil))
        self.defaults = defaults
        ignored = Set(defaults.stringArray(forKey: "ignoredIssues") ?? [])
        self.backend = backend
        access = backend.access
        self.backupFolder = backupFolder
            ?? URL.applicationSupportDirectory.appending(path: "Contacty/Backups", directoryHint: .isDirectory)
    }

    /// Where new cards go: the account holding most of the cards, since that is the one on the phone.
    /// The Mac's own default may be an account the phone does not show.
    var homeAccountID: String {
        let counts = Dictionary(grouping: data.people, by: \.accountID).mapValues(\.count), usual = backend.defaultAccountID
        guard let best = counts.values.max(), counts[usual, default: 0] < best else { return usual }
        return data.accounts.first { counts[$0.id] == best }?.id ?? usual
    }

    func start() async {
        access = backend.access
        if access == .granted { await reload() }
    }

    func requestAccess() async {
        if access == .unknown { _ = await backend.requestAccess() }
        else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!) }
        await start()
    }

    /// Sync arrives in bursts, so wait for it to settle before reading again.
    func storeChanged(after delay: Duration = .seconds(1)) {
        pending?.cancel()
        // What happens later on its own is not part of the change being recorded.
        Self.$recorder.withValue(nil) {
            pending = Task {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                photos.removeAllObjects()
                pending = nil
                await start()
                await renewCallerPosters()
            }
        }
    }

    func reload() async {
        // One read at a time; a request made meanwhile runs once the current read ends.
        if reading { again = true; return }
        reading = true
        defer { reading = false }
        repeat {
            again = false
            let mine = generation
            let backend = backend
            let result = await Self.background { Result { try backend.load() } }
            // Something was saved during the read, so this copy is already old.
            if mine != generation { again = true; continue }
            switch result {
            case .success(var fresh):
                recent.removeAll { $0.time.timeIntervalSinceNow < -30 }
                // For a few seconds after a removal the database may still return what was removed.
                fresh.apply(recent.map(\.change))
                await show(fresh)
            case .failure(let e): message = tr("Could not read your contacts: \(e.localizedDescription)"); loaded = true
            }
        } while again
        await readPosters()
    }

    private func readPosters() async {
        let backend = backend
        guard backend.canUsePosters else { return }
        // Read through a poor moment, the known list stays.
        if let owners = await Self.background({ try? Set(backend.posters(nil).map(\.contactID)) }) { posters = owners; posterVersion += 1 }
    }

    private func show(_ fresh: Snapshot) async {
        let mine = generation
        let (sorted, companies, tree, prefixes, facets, found) = await Self.background {
            var s = fresh
            s.sortGroups()
            return (s, s.companies, s.companyTree, s.prefixes, Dictionary(uniqueKeysWithValues: Facet.all.map { ($0, s.values($0)) }), Doctor.examine(s))
        }
        guard mine == generation else { again = true; return }
        (data, self.companies, self.companyTree, self.prefixes, self.facetValues, self.found) = (sorted, companies, tree, prefixes, facets, found)
        version += 1
        loaded = true
    }

    private static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: .userInitiated, operation: work).value
    }
    private static func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated, operation: work).value
    }

    private func store(_ changes: [Change]) async throws {
        let backend = backend
        do { try await Self.offMain { try backend.perform(changes) } }
        catch where backend.isNoteRefusal(error) { try await saveAroundNotes(changes) }
    }

    /// Saves to the contacts database, checks that everything arrived, then mirrors the same changes in the window.
    func commit(_ changes: [Change]) async throws {
        guard !changes.isEmpty else { return }
        let backend = backend, before = try await cardsBefore(changes)
        try await store(changes)
        generation += 1
        // Whatever the check finds, the save has happened: the list and the history must know about it.
        let (saved, loss) = await verify(changes)
        try writeDown(changes, before, saved)
        for change in changes {
            switch change {
            case .delete, .deleteGroup, .removeMember: recent.append((.now, change))
            case .addMember(let c, let id):
                recent.removeAll { if case .removeMember(let old, let g) = $0.change { old.identifier == c.identifier && g == id } else { false } }
            case .create(let c, _), .update(let c): photos.removeObject(forKey: c.identifier as NSString)
            default: break
            }
        }
        var next = data
        next.apply(changes)
        if changes.contains(where: { if case .createGroup = $0 { true } else { false } }) {
            let known = Set(data.accounts.flatMap(\.groups).map(\.id))
            next.accounts = try await Self.offMain { try backend.loadAccounts() }
            for case .createGroup(let name, let account) in changes {
                record((next.account(account)?.groups ?? []).filter { $0.name == name && !known.contains($0.id) }.map { Deed.groupMade(id: $0.id) })
            }
            next.apply(recent.map(\.change))
        }
        await show(next)
        storeChanged(after: .seconds(3))
        if let loss { throw loss }
    }

    private func cardsBefore(_ changes: [Change]) async throws -> [String: CNContact] {
        let ids = changes.compactMap { change -> String? in if case .update(let c) = change { c.identifier } else { nil } }
        guard Self.recorder != nil, !ids.isEmpty else { return [:] }
        let backend = backend
        return try await Self.offMain { Dictionary(try backend.fullCards(ids).map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a }) }
    }

    /// Reads the saved cards again. The system can report success and still leave something out, so what is missing is saved again,
    /// and if it still does not arrive the person is told. Returns the cards as they really are now, and what went wrong.
    private func verify(_ changes: [Change]) async -> (saved: [String: CNContact], loss: Error?) {
        var wanted: [String: CNContact] = [:]
        for change in changes {
            switch change {
            case .create(let c, _), .update(let c): wanted[c.identifier] = c.copy() as? CNContact
            default: break
            }
        }
        guard !wanted.isEmpty else { return ([:], nil) }
        let backend = backend, ids = Array(wanted.keys)
        for attempt in 0..<4 {
            var read: [CNContact]?
            for _ in 0..<5 where read == nil {
                read = await Self.background { try? backend.fullCards(ids) }
                if read == nil { try? await Task.sleep(for: .milliseconds(200)) }
            }
            // A card deleted on another device a moment ago cannot be read, and there is nothing left to check.
            guard let read else { return ([:], nil) }
            let saved = Dictionary(read.map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
            let short = read.filter { !CardPart.missing(wanted[$0.identifier] ?? $0, in: $0).isEmpty }
            if short.isEmpty { return (saved, nil) }
            if attempt == 3 {
                let names = short.prefix(5).map { Person(card: $0, accountID: "", groupIDs: []).name }.joined(separator: tr(", "))
                return (saved, Failure(tr("Some information did not reach these cards: \(names). Choose Undo to bring them back as they were.")))
            }
            do {
                try await store(short.map { now in
                    let full = CardPart.open(wanted[now.identifier] ?? now), c = CardPart.open(now)
                    for part in CardPart.missing(full, in: now) { part.copy(full, c) }
                    return .update(c)
                })
            } catch { return (saved, error) }
        }
        return ([:], nil)
    }

    /// Notes what these changes did, before the list in the window follows them.
    private func writeDown(_ changes: [Change], _ before: [String: CNContact], _ saved: [String: CNContact]) throws {
        guard Self.recorder != nil else { return }
        let known = Dictionary(data.people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var deeds: [Deed] = []
        for change in changes {
            switch change {
            case .create(let c, _): deeds.append(.created(id: c.identifier))
            case .update(let c):
                guard let old = before[c.identifier] else { continue }
                deeds.append(.updated(id: c.identifier, before: try CardPart.pack(old), after: try CardPart.pack(saved[c.identifier] ?? c)))
            case .delete(let c):
                let p = known[c.identifier]
                deeds += (p?.groupIDs ?? []).sorted().map { .left(id: c.identifier, group: $0) }
                deeds.append(.deleted(id: c.identifier, card: try CardPart.pack(c), accountID: p?.accountID ?? homeAccountID))
            // Its identifier is known only once the accounts are read again.
            case .createGroup: break
            case .renameGroup(let id, let name): deeds.append(.groupRenamed(id: id, from: data.group(id)?.name ?? name, to: name))
            case .deleteGroup(let id):
                guard let g = data.group(id) else { continue }
                deeds += data.people(in: .group(id)).map { .left(id: $0.id, group: id) }
                deeds.append(.groupGone(id: id, name: g.name, accountID: g.accountID))
            case .addMember(let c, let id): if known[c.identifier]?.groupIDs.contains(id) != true { deeds.append(.joined(id: c.identifier, group: id)) }
            case .removeMember(let c, let id): deeds.append(.left(id: c.identifier, group: id))
            }
        }
        record(deeds)
    }

    /// Saves a note and writes down what it was.
    func setNote(_ note: String, _ id: String, was old: String? = nil) throws {
        let before = try old ?? backend.note(id)
        try backend.setNote(note, id)
        record([.note(id: id, before: before, after: note)])
    }

    /// The system refuses edits by other apps to a card that has a note. The note is set aside through the
    /// Contacts app, the edit is saved, and the note is put back. A copy on disk covers a crash in between.
    private func saveAroundNotes(_ changes: [Change]) async throws {
        var notes: [String: String] = [:]
        for change in changes {
            let ids: [String] = switch change {
            case .update(let c): [c.identifier]
            case .addMember(let c, _), .removeMember(let c, _): [c.identifier]
            // Deleting a group touches every card in it.
            case .deleteGroup(let id): data.people(in: .group(id)).map(\.id)
            default: []
            }
            for id in ids where notes[id] == nil {
                let note = try backend.note(id)
                if !note.isEmpty { notes[id] = note }
            }
        }
        guard !notes.isEmpty else { throw Failure(tr("The system refused this change.")) }
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        try JSONEncoder().encode(notes).write(to: notesInFlight, options: .atomic)

        var failure: Error?
        do {
            for id in notes.keys { try backend.setNote("", id) }
            let backend = backend
            for attempt in 1...20 {
                do { try await Self.offMain { try backend.perform(changes) }; break }
                catch where backend.isNoteRefusal(error) && attempt < 20 {
                    // The removal comes from another process and takes a moment to be seen here.
                    try await Task.sleep(for: .milliseconds(300))
                }
            }
        } catch { failure = error }
        try await restoreNotes()
        if let failure { throw failure }
    }

    private var notesInFlight: URL { backupFolder.appending(path: "notes-to-restore.json") }

    private func restoreNotes() async throws {
        guard let saved = try? Data(contentsOf: notesInFlight),
              let notes = try? JSONDecoder().decode([String: String].self, from: saved) else { return }
        for (id, note) in notes {
            var back = false
            for _ in 0..<5 where !back {
                // A note written meanwhile on another device is left alone.
                if try backend.note(id).isEmpty { try? backend.setNote(note, id) }
                back = try !backend.note(id).isEmpty
                if !back { try await Task.sleep(for: .milliseconds(300)) }
            }
            guard back else { throw Failure(tr("The note of one card has not been put back yet. Its text is safe in the backups folder, and Contacty will restore it the next time it opens.")) }
        }
        try FileManager.default.removeItem(at: notesInFlight)
    }

    /// Finishes what a crash or a forced quit may have interrupted.
    func recover() async {
        guard access == .granted, FileManager.default.fileExists(atPath: notesInFlight.path) else { return }
        await run { try await restoreNotes() }
    }

    /// With a title, what `work` does can be taken back as one change. Even when it fails halfway: what was saved until then counts.
    @discardableResult private func run(_ title: String? = nil, _ work: () async throws -> Void) async -> Bool {
        guard let title else { return await attempt(work) }
        return await asOne(title) { await attempt(work) }
    }

    /// Several steps that are one change to the person.
    private func asOne<T>(_ title: String, _ work: () async -> T) async -> T {
        if Self.recorder != nil { return await work() }
        let recorder = Recorder()
        let result = await Self.$recorder.withValue(recorder) { await work() }
        // The Arabic reasons are written for file names, with hyphens between the words.
        history.add(title.replacingOccurrences(of: "-", with: " "), recorder.close())
        return result
    }

    @discardableResult func attempt(_ work: () async throws -> Void) async -> Bool {
        busy = true
        defer { busy = false }
        do { try await work(); return true } catch {
            tell(tr("Saving did not finish: \(error.localizedDescription)"), failed: true)
            await reload()
            return false
        }
    }

    func cards(_ people: [Person]) async throws -> [CNContact] {
        // Contacts rejects a request for zero cards as an invalid one.
        guard !people.isEmpty else { return [] }
        let backend = backend, ids = people.map(\.id)
        return try await Self.offMain { try backend.fullCards(ids) }
    }

    /// Reads the cards fresh, edits them and saves only what `edit` touched.
    private func edit(_ people: [Person], _ edit: (CNMutableContact) -> Void) async throws {
        try await commit(try await cards(people).map { let c = $0.mutableCopy() as! CNMutableContact; edit(c); return .update(c) })
    }

    func photo(_ id: String) async -> NSImage? {
        if let known = photos.object(forKey: id as NSString) { return known }
        let backend = backend
        guard let data = await Self.background({ backend.thumbnail(id) }), let image = NSImage(data: data) else { return nil }
        photos.setObject(image, forKey: id as NSString)
        return image
    }

    // MARK: Cards

    /// Returns the saved card's identifier.
    func save(_ draft: Draft, editing person: Person?) async -> String? {
        var id: String?
        let ok = await run(person == nil ? tr("New Contact") : tr("Edit")) {
            let card: CNMutableContact
            if let person {
                let old = try await cards([person])[0]
                try backup([old], tr("Edit"), notes: draft.originalNote.map { [$0] } ?? [])
                card = old.mutableCopy() as! CNMutableContact
                draft.apply(to: card)
                try await commit([.update(card)])
                if draft.noteChanged { try setNote(draft.note!.trimmingCharacters(in: .whitespacesAndNewlines), card.identifier, was: draft.originalNote) }
            } else {
                card = CNMutableContact()
                draft.apply(to: card)
                try await commit([.create(card, accountID: draft.accountID)])
                if draft.noteChanged { try setNote(draft.note!.trimmingCharacters(in: .whitespacesAndNewlines), card.identifier, was: "") }
            }
            id = card.identifier
            let before = person?.groupIDs ?? []
            let changes = draft.groups.subtracting(before).map { Change.addMember(card, groupID: $0) }
                + before.subtracting(draft.groups).map { Change.removeMember(card, groupID: $0) }
            try await commit(changes)
        }
        return ok ? id : nil
    }

    /// With `withNotes`, notes join the backup, and nothing is deleted if they cannot be read.
    func delete(_ people: [Person], withNotes: Bool = false) async {
        await run(tr("Delete")) {
            let cards = try await cards(people), notes = withNotes ? try people.map { try backend.note($0.id) } : []
            let posters = try await backupPosters(people.map(\.id), tr("Delete"))
            try backup(cards, tr("Delete"), notes: notes)
            recordLosing(people, posters, notes)
            try await commit(cards.map { .delete($0) })
            await clearPosters(people.map(\.id))
        }
    }

    /// The posters and notes that go together with cards about to be deleted.
    private func recordLosing(_ people: [Person], _ posters: [Poster], _ notes: [String]) {
        record(posters)
        record(zip(people, notes).filter { !$1.isEmpty }.map { Deed.note(id: $0.id, before: $1, after: "") })
    }
    /// Only the poster in use counts: any others were already behind it.
    func record(_ posters: [Poster]) {
        record(Dictionary(grouping: posters, by: \.contactID).map { id, list in
            Deed.poster(id: id, before: list.max { ($0.used ?? .distantPast) < ($1.used ?? .distantPast) })
        })
    }

    /// One prepared change to one card.
    struct Edit {
        let card: CNMutableContact
        var original: CNContact?
        var touched = false
        var add = Set<String>(), remove = Set<String>()
        var note: String?
        var oldNote = ""
    }

    /// Saves any number of prepared changes together.
    func update(_ edits: [Edit]) async {
        await run(tr("Edit")) {
            try backup(edits.compactMap(\.original), tr("Edit"), notes: edits.map(\.oldNote))
            try await commit(edits.filter(\.touched).map { .update($0.card) })
            try await finish(edits)
        }
    }
    func create(_ edits: [Edit], in accountID: String) async {
        await run(tr("New Contact")) {
            try await commit(edits.map { .create($0.card, accountID: accountID) })
            try await finish(edits)
        }
    }
    private func finish(_ edits: [Edit]) async throws {
        try await commit(edits.flatMap { e in
            e.add.map { .addMember(e.card, groupID: $0) } + e.remove.map { .removeMember(e.card, groupID: $0) }
        })
        for e in edits { if let note = e.note { try setNote(note, e.card.identifier, was: e.oldNote) } }
    }

    func setCompany(_ name: String, for people: [Person]) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = name.isEmpty ? tr("Remove Company") : tr("Change Company")
        await run(title) {
            let targets = people.filter { $0.card.organizationName != name }
            try backup(try await cards(targets), title)
            try await edit(targets) { c in
                // Many cards hold nothing but a company. Clearing it would leave them nameless, so it becomes the name.
                if name.isEmpty, [c.givenName, c.middleName, c.familyName, c.nickname].allSatisfy(\.isEmpty) {
                    c.givenName = c.organizationName
                    c.contactType = .person
                }
                c.organizationName = name
            }
        }
    }

    /// The shown names of a place in the company tree.
    func placeNames(_ scope: Scope) -> (company: String, department: String, job: String) {
        let (c, d, j): (String, String?, String?) = switch scope {
        case .company(let c): (c, nil, nil)
        case .place(let c, let d, let j): (c, d, j)
        default: ("", nil, nil)
        }
        guard let node = companyTree.lazy.flatMap(\.companies).first(where: { $0.id == c }) else { return ("", "", "") }
        let unit = d.flatMap { d in node.departments.first { $0.id == d } }
        let jobs = d == nil || d == "" ? node.jobs + node.departments.flatMap(\.jobs) : (unit?.jobs ?? [])
        return (node.company.name, unit?.department.name ?? "", j.flatMap { j in jobs.first { $0.id == j }?.name } ?? "")
    }
    func placeTitle(_ c: String, _ d: String?, _ j: String?) -> String {
        let n = placeNames(.place(company: c, department: d, job: j))
        return [n.company, n.department, n.job].filter { !$0.isEmpty }.joined(separator: " › ")
    }

    /// Puts people in a company, and in a department and job title when given. Nothing else on the card changes.
    func place(_ people: [Person], company: String, department: String?, job: String?) async {
        await run(tr("Move to Company")) {
            let targets = people.filter { p in
                p.card.organizationName != company || (department.map { p.card.departmentName != $0 } ?? false)
                    || (job.map { p.card.jobTitle != $0 } ?? false)
            }
            try backup(try await cards(targets), tr("Move to Company"))
            try await edit(targets) { c in
                c.organizationName = company
                if let department { c.departmentName = department }
                if let job { c.jobTitle = job }
            }
        }
    }

    /// Sets several shared fields on many cards at once. An empty value clears that field.
    @discardableResult func bulkEdit(_ people: [Person], _ changes: [ValueField: String]) async -> Bool {
        let changes = changes.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return await run(tr("Edit Many")) {
            let targets = people.filter { p in changes.contains { f, v in f.values(p.card).first ?? "" != v } }
            try backup(try await cards(targets), tr("Edit Many"))
            try await edit(targets) { c in
                // A card that holds nothing but a company keeps it as its name when the company is cleared.
                if changes[.company] == "", [c.givenName, c.middleName, c.familyName, c.nickname].allSatisfy(\.isEmpty) {
                    c.givenName = c.organizationName
                    c.contactType = .person
                }
                for (f, v) in changes { f.set(c, to: v) }
            }
        }
    }

    func setPrefix(_ prefix: String, for people: [Person]) async {
        let prefix = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        await run(tr("Prefix")) {
            let targets = people.filter { $0.card.namePrefix != prefix }
            try backup(try await cards(targets), tr("Prefix"))
            try await edit(targets) { $0.namePrefix = prefix }
        }
    }

    /// Changes one value of a field on every card that holds it. Returns how many cards changed.
    @discardableResult func replace(_ field: ValueField, _ key: String, with new: String) async -> Int {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        let targets = data.people.filter { field.holds($0.card, key) && field.values($0.card).contains { field.key($0) == key && $0 != new } }
        guard !targets.isEmpty else { return 0 }
        // Clearing the company of a card known by nothing else keeps it as the name.
        if field == .company, new.isEmpty { await setCompany("", for: targets); return targets.count }
        let ok = await run(tr("Unify \(field.title)")) {
            try backup(try await cards(targets), tr("Unify \(field.title)"))
            try await edit(targets) { field.replace($0, key, with: new) }
        }
        return ok ? targets.count : 0
    }

    func renameCompany(_ company: Company, to name: String) async {
        await setCompany(name, for: data.people(in: .company(company.id)))
    }

    /// Removes the company from its cards; the cards themselves stay.
    func removeCompany(_ company: Company) async {
        await setCompany("", for: data.people(in: .company(company.id)))
    }

    func numbersToUnify(_ people: [Person]) -> [Person] {
        people.filter { $0.card.phoneNumbers.contains { Normalize.saudiMobile($0.value.stringValue) != nil } }
    }

    func unifyNumbers(_ people: [Person]) async {
        await run(tr("Unify Numbers")) {
            let targets = numbersToUnify(people)
            try backup(try await cards(targets), tr("Unify Numbers"))
            try await edit(targets) { c in
                c.phoneNumbers = c.phoneNumbers.map { v in
                    Normalize.saudiMobile(v.value.stringValue).map { v.settingValue(CNPhoneNumber(stringValue: $0)) } ?? v
                }
            }
        }
    }

    /// Rewrites how numbers begin. Returns how many numbers changed, or nil when the saving failed.
    func replacePrefixes(_ from: [String], with to: String, of people: [Person]) async -> Int? {
        let plan = PhonePrefix.plan(people, from: from, to: to)
        let ok = await run(tr("Number Beginnings")) {
            try backup(try await cards(plan.people), tr("Number Beginnings"))
            try await edit(plan.people) { PhonePrefix.apply($0, from: from, to: to) }
        }
        return ok ? plan.numbers : nil
    }

    /// Puts people in a group of this name, making it when there is none. A group holds one account's cards, so each account gets its own.
    func makeGroup(_ name: String, with people: [Person]) async -> [GroupInfo] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines), key = Normalize.text(name)
        var groups: [GroupInfo] = []
        let ok = await run(tr("New Group")) {
            guard !name.isEmpty, !people.isEmpty else { throw Failure(tr("This group has no cards.")) }
            for account in data.accounts {
                let mine = people.filter { $0.accountID == account.id }
                if mine.isEmpty { continue }
                let known = Set(account.groups.map(\.id))
                var group = account.groups.first { Normalize.text($0.name) == key }
                if group == nil {
                    try await commit([.createGroup(name: name, accountID: account.id)])
                    group = data.account(account.id)?.groups.first { !known.contains($0.id) && $0.name == name }
                }
                guard let group else { throw Failure(tr("The group was created but has not appeared yet. Try again in a moment to add the cards to it.")) }
                try await commit(mine.filter { !$0.groupIDs.contains(group.id) }.map { .addMember($0.card, groupID: group.id) })
                groups.append(group)
            }
        }
        return ok ? groups : []
    }

    /// Gives the group's members a value in one field. The group goes only after that is saved.
    func turn(_ g: GroupInfo, into field: ValueField, _ value: String, keepOthers: Bool, deleting: Bool) async -> Bool {
        await asOne(tr("Edit Many")) { await fill(g, field, value, keepOthers, deleting) }
    }
    private func fill(_ g: GroupInfo, _ field: ValueField, _ value: String, _ keepOthers: Bool, _ deleting: Bool) async -> Bool {
        let plan = Assignment(field, value, data.people(in: .group(g.id)))
        guard await bulkEdit(plan.targets(keepOthers: keepOthers), [field: value]) else { return false }
        return deleting ? await run {
            do { try await commit([.deleteGroup(id: g.id)]) } catch {
                throw Failure(tr("The cards received the value “\(value)”, but the group “\(g.name)” was not deleted. \(error.localizedDescription)"))
            }
        } : true
    }

    /// Merges into `primary`. The other cards are deleted only after the database confirms that
    /// the kept card holds all of their fields, notes and groups.
    func merge(_ people: [Person], into primary: Person, name: PersonName) async -> Bool {
        await run(tr("Merge")) {
            let others = people.filter { $0.id != primary.id }
            let originals = try await cards([primary] + others)
            // Read first: if notes cannot be read, stop before touching anything.
            let notes = try ([primary] + others).map { try backend.note($0.id) }
            try backup(originals, tr("Merge"), notes: notes)
            let old = try await backupPosters(([primary] + others).map(\.id), tr("Merge"))

            // The kept card takes over a poster when it has none of its own. It comes before the save below, which sends it to the phone.
            if !old.contains(where: { $0.contactID == primary.id }), let poster = old.max(by: { ($0.used ?? .distantPast) < ($1.used ?? .distantPast) }) {
                try await put(poster, on: primary.id)
            }

            let target = originals[0].mutableCopy() as! CNMutableContact
            if !name.isEmpty { name.apply(to: target) }
            // The kept card's own old name counts as information too.
            Merger.merge(originals, into: target)
            let groups = primary.groupIDs.union(others.flatMap(\.groupIDs)).filter { data.group($0)?.accountID == primary.accountID }
            try await commit([.update(target)] + groups.subtracting(primary.groupIDs).map { .addMember(target, groupID: $0) })
            let note = Merger.notes(notes)
            if note != notes[0] { try setNote(note, primary.id, was: notes[0]) }

            var complete = false
            for _ in 0..<20 where !complete {
                let saved = try await cards([primary])[0]
                complete = Merger.holdsEverything(saved, from: originals)
                if complete { complete = try Merger.notes([backend.note(primary.id)]) == note }
                if !complete { try await Task.sleep(for: .milliseconds(500)) }
            }
            guard complete else {
                throw Failure(tr("Contacty could not confirm that everything reached the card that stays, so no card was deleted."))
            }
            recordLosing(others, old.filter { $0.contactID != primary.id }, Array(notes.dropFirst()))
            try await commit(originals.dropFirst().map { .delete($0) })
            await clearPosters(others.map(\.id))
        }
    }

    // MARK: Posters

    func poster(_ id: String) async throws -> Poster? {
        let backend = backend
        guard backend.canUsePosters else { return nil }
        return try await Self.offMain { try backend.posters([id]).max { ($0.used ?? .distantPast) < ($1.used ?? .distantPast) } }
    }
    func posterPicture(_ id: String) async -> CGImage? {
        guard let poster = try? await poster(id) else { return nil }
        return await Self.background { PosterImage.image(poster) }
    }

    /// Saves the new poster, makes sure it is there, and only then removes the ones before it.
    func put(_ poster: Poster, on id: String) async throws {
        let backend = backend
        var fresh = poster
        (fresh.id, fresh.contactID, fresh.used) = (UUID().uuidString, id, .now)
        let new = fresh
        if Self.recorder != nil { record([.poster(id: id, before: try await self.poster(id))]) }
        try await Self.offMain {
            let before = try backend.posters([id]).map(\.id)
            try backend.addPoster(new)
            guard try backend.posters([id]).contains(where: { $0.id == new.id && $0.data == new.data }) else {
                throw Failure(tr("The poster did not reach the card. What was on it stays as it was."))
            }
            for old in before { try backend.removePoster(old) }
        }
        posters.insert(id)
    }

    /// The system keeps a poster after its card is deleted. The card is gone and the poster is in the backup, so a refusal here changes nothing.
    func clearPosters(_ ids: [String]) async {
        let backend = backend
        guard backend.canUsePosters else { return }
        try? await Self.offMain { for p in try backend.posters(ids) { try backend.removePoster(p.id) } }
        posters.subtract(ids)
    }

    /// The Mac sends a poster to the phone only along with its card, so the card is saved again as it is.
    func send(_ people: [Person]) async throws {
        do { try await edit(people) { _ in } } catch {
            throw Failure(tr("The poster changed on this Mac but has not been sent to the iPhone yet. It will arrive with the next edit of the card. (\(error.localizedDescription))"))
        }
    }

    @discardableResult func setPoster(_ picture: CGImage, crop: PosterCrop = PosterCrop(), for people: [Person]) async -> Bool {
        await run(tr("Poster")) {
            defer { posterVersion += 1 }
            try await backupPosters(people.map(\.id), tr("Poster"))
            for p in people { try await put(try await Self.offMain { try PosterImage.make(picture, crop: crop, for: p.id) }, on: p.id) }
            try await send(people)
        }
    }

    @discardableResult func removePosters(_ people: [Person]) async -> Bool {
        await run(tr("Poster")) {
            defer { posterVersion += 1 }
            let backend = backend, ids = people.map(\.id)
            record(try await backupPosters(ids, tr("Poster")))
            try await Self.offMain {
                for p in try backend.posters(ids) { try backend.removePoster(p.id) }
                guard try backend.posters(ids).isEmpty else { throw Failure(tr("The poster was not removed.")) }
            }
            posters.subtract(ids)
            try await send(people)
        }
    }

    /// Brings back the poster this card had before its last change. The one it has now is kept, so doing it again undoes it.
    @discardableResult func restorePoster(_ person: Person) async -> Bool {
        await run(tr("Poster")) {
            defer { posterVersion += 1 }
            let now = try await poster(person.id), folder = backupFolder, id = person.id
            let saved = try await Self.offMain { () -> Poster? in
                let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(Self.posterFile) }
                return names.sorted(by: >).lazy.compactMap { name in
                    try? PropertyListDecoder().decode(Poster.self, from: Data(contentsOf: folder.appending(path: name)))
                }.first { $0.contactID == id && $0.data != now?.data }
            }
            guard let saved else { throw Failure(tr("No earlier poster is saved for this card.")) }
            try await backupPosters([id], tr("Poster"))
            try await put(saved, on: id)
            try await send([person])
        }
    }

    // MARK: Caller posters

    private var callerFolder: URL { backupFolder.appending(path: "Caller Posters", directoryHint: .isDirectory) }
    @ObservationIgnored private var callerRecords: [String: CallerRecord]?
    /// Cards whose poster could not be renewed, or is no longer ours; not tried again until the app restarts.
    @ObservationIgnored private var leaveAlone = Set<String>()
    private func records() -> [String: CallerRecord] {
        if let callerRecords { return callerRecords }
        let read = (try? PropertyListDecoder().decode([String: CallerRecord].self, from: Data(contentsOf: callerFolder.appending(path: "records.plist")))) ?? [:]
        callerRecords = read
        return read
    }
    func callerInfo(_ p: Person, note: String = "") -> CallerInfo {
        CallerInfo(p, groups: p.groupIDs.compactMap { data.group($0)?.name }.sorted(), note: note)
    }

    /// Draws what the call screen does not show onto a poster and saves it. A picture already used as the poster stays behind the text.
    /// The note is left out unless asked for: anyone near the phone can read the poster.
    @discardableResult func makeCallerPosters(_ people: [Person], note: Bool = false, byItself: Bool = false) async -> Bool {
        await run(byItself ? nil : tr("Poster")) {
            defer { posterVersion += 1 }
            let backend = backend
            let plan = try people.map { p in (p, callerInfo(p, note: note ? try backend.note(p.id) : "")) }.filter { !$1.isEmpty }
            guard !plan.isEmpty else { throw Failure(tr("This card has nothing else to write on a poster. Add a company, a job title or a city, for example.")) }
            var all = records(), done: [Person] = []
            do {
                for (p, info) in plan {
                    let now = try await poster(p.id), old = now.flatMap { all[CallerRecord.key($0)] }
                    var background: CGImage?
                    if let now, let old { if old.background { background = (try? Data(contentsOf: callerFolder.appending(path: CallerRecord.key(now) + ".heic"))).flatMap(PosterImage.picture) } }
                    else if let now {
                        try await backupPosters([p.id], tr("Poster"))
                        background = await Self.background { PosterImage.image(now) }
                    }
                    let photo = p.hasPhoto ? try await cards([p])[0].imageData.flatMap(PosterImage.picture) : nil
                    let picture = try CallerPoster.draw(info, background: background, photo: photo)
                    let new = try await Self.offMain { try PosterImage.make(picture, for: p.id) }, key = CallerRecord.key(new)
                    // Written first: without its record the text would later be taken for a picture.
                    try FileManager.default.createDirectory(at: callerFolder, withIntermediateDirectories: true)
                    if let background { try PosterImage.encode(background, .heic, 0.9).write(to: callerFolder.appending(path: key + ".heic")) }
                    all[key] = CallerRecord(contactID: p.id, text: callerInfo(p).text, note: note, made: .now, mark: callerInfo(p).mark, background: background != nil)
                    try PropertyListEncoder().encode(all).write(to: callerFolder.appending(path: "records.plist"), options: .atomic)
                    callerRecords = all
                    try await put(new, on: p.id)
                    leaveAlone.remove(p.id)
                    done.append(p)
                }
            } catch {
                // What is already on the Mac still goes to the phone.
                if !done.isEmpty { try? await send(done) }
                throw error
            }
            try await send(done)
        }
    }

    /// A poster made from a card follows the card: when its information changes, here or on the phone, it is drawn again.
    func renewCallerPosters() async {
        guard backend.canUsePosters, loaded, !busy else { return }
        let latest = Dictionary(records().map { ($0.value.contactID, $0) }) { $0.value.made > $1.value.made ? $0 : $1 }
        for p in data.people where posters.contains(p.id) && !leaveAlone.contains(p.id) {
            guard let (key, record) = latest[p.id] else { continue }
            let info = callerInfo(p), changed = record.mark.map { $0 != info.mark } ?? (record.text != info.text)
            guard changed, !info.isEmpty else { continue }
            leaveAlone.insert(p.id)
            guard let now = try? await poster(p.id), CallerRecord.key(now) == key else { continue }
            await makeCallerPosters([p], note: record.note, byItself: true)
        }
    }

    nonisolated private static let posterFile = ".poster"
    @discardableResult func backupPosters(_ ids: [String], _ reason: String) async throws -> [Poster] {
        let backend = backend, folder = backupFolder, name = Self.stamp(reason)
        guard backend.canUsePosters, !ids.isEmpty else { return [] }
        return try await Self.offMain {
            let list = try backend.posters(ids)
            if !list.isEmpty { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            for (i, p) in list.enumerated() {
                let encoder = PropertyListEncoder(); encoder.outputFormat = .binary
                try encoder.encode(p).write(to: folder.appending(path: "\(name) \(i + 1)\(Self.posterFile)"), options: .atomic)
            }
            return list
        }
    }

    // MARK: Issues

    func ignore(_ issue: Issue) { ignored.insert(issue.id) }
    func restoreIgnored() { ignored = [] }

    func repair(_ kind: IssueKind, _ people: [Person]) async {
        await run(tr("Repair")) {
            try backup(try await cards(people), tr("Repair"))
            try await edit(people) { Doctor.repair(kind, $0) }
        }
    }

    /// The shared number or address belongs to `owner`; the other cards lose it.
    func detach(_ issue: Issue, owner: Person) async {
        await run(tr("Separate")) {
            let others = issue.people.filter { $0.id != owner.id }
            try backup(try await cards(others), tr("Separate"))
            try await edit(others) { Doctor.detach(issue, $0) }
        }
    }

    /// Takes only the faulty number or address off the card.
    func removeValue(_ issue: Issue) async {
        await run(tr("Delete Value")) {
            try backup(try await cards(issue.people), tr("Delete Value"))
            try await edit(issue.people) { c in
                if issue.kind == .badPhone { c.phoneNumbers.removeAll { $0.value.stringValue == issue.value } }
                if issue.kind == .badEmail { c.emailAddresses.removeAll { $0.value as String == issue.value } }
            }
        }
    }

    func markAsCompany(_ p: Person) async {
        await run(tr("Edit")) {
            try backup(try await cards([p]), tr("Edit"))
            try await edit([p]) { $0.contactType = .organization }
        }
    }

    func setName(_ name: String, for p: Person) async {
        await run(tr("Edit")) {
            try backup(try await cards([p]), tr("Edit"))
            try await edit([p]) { PersonName(given: name).apply(to: $0) }
        }
    }

    // MARK: Groups

    func createGroup(_ name: String, in accountID: String, with people: [Person] = []) async {
        await asOne(tr("New Group")) { await makeAndFill(name, accountID, people) }
    }
    private func makeAndFill(_ name: String, _ accountID: String, _ people: [Person]) async {
        let old = Set(data.account(accountID)?.groups.map(\.id) ?? [])
        let made = await run { try await commit([.createGroup(name: name, accountID: accountID)]) }
        guard made else { return }
        if !people.isEmpty, let new = data.account(accountID)?.groups.first(where: { !old.contains($0.id) && $0.name == name }) {
            await add(people, to: new)
        }
    }
    func renameGroup(_ g: GroupInfo, to name: String) async { await run(tr("Rename Group")) { try await commit([.renameGroup(id: g.id, name: name)]) } }
    func deleteGroup(_ g: GroupInfo) async { await run(tr("Delete Group")) { try await commit([.deleteGroup(id: g.id)]) } }

    /// A group can only hold cards from its own account.
    func add(_ people: [Person], to g: GroupInfo) async {
        let fitting = people.filter { $0.accountID == g.accountID }
        let new = fitting.filter { !$0.groupIDs.contains(g.id) }
        if !new.isEmpty {
            guard await run(tr("Add to Group"), { try await commit(new.map { .addMember($0.card, groupID: g.id) }) }) else { return }
        }
        let skipped = people.count - fitting.count
        if skipped > 0 {
            tell(tr("Not added to “\(g.name)”: \(skipped) cards. They are kept in another account, and a group takes only cards of its own account."))
        }
    }
    func remove(_ people: [Person], from g: GroupInfo) async {
        let ids = Set(people.map(\.id))
        await run(tr("Remove from Group")) {
            // Membership is read from the current data: the caller may hold an older copy of the card.
            try await commit(data.people.filter { ids.contains($0.id) && $0.groupIDs.contains(g.id) }
                .map { .removeMember($0.card, groupID: g.id) })
        }
    }

    // MARK: Files

    func importCards(_ url: URL, into accountID: String) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var count = 0
        let ok = await run(tr("Import Cards")) {
            let cards = try CNContactVCardSerialization.contacts(with: Data(contentsOf: url))
            guard !cards.isEmpty else { throw Failure(tr("This file has no cards.")) }
            count = cards.count
            try await commit(cards.map { .create($0.mutableCopy() as! CNMutableContact, accountID: accountID) })
        }
        if ok { message = tr("Imported \(count) cards.") }
    }

    func vCard(_ people: [Person]) throws -> Data { try CNContactVCardSerialization.data(with: backend.fullCards(people.map(\.id))) }

    private static func stamp(_ reason: String) -> String {
        let stamp = Date.now.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
                                                 locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        return "\(stamp) \(reason) \(UUID().uuidString.prefix(4))"
    }

    func backup(_ cards: [CNContact], _ reason: String, notes: [String] = []) throws {
        guard !cards.isEmpty else { return }
        try FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        let name = Self.stamp(reason)
        try CNContactVCardSerialization.data(with: cards).write(to: backupFolder.appending(path: name + ".vcf"), options: .atomic)
        // vCard files written by the system carry neither photos nor notes.
        for (i, card) in cards.enumerated() {
            if let image = card.imageData { try image.write(to: backupFolder.appending(path: tr("\(name) photo \(i + 1).jpg")), options: .atomic) }
        }
        let text = zip(cards, notes).filter { !$1.isEmpty }
            .map { "\(PersonName($0).full) \($0.organizationName)\n\($1)" }.joined(separator: "\n\n———\n\n")
        if !text.isEmpty { try Data(text.utf8).write(to: backupFolder.appending(path: name + tr(" notes.txt")), options: .atomic) }
    }

    /// How many backups there are and how much room they take.
    func backupSize() async -> (count: Int, bytes: Int) {
        let folder = backupFolder
        return await Self.background {
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])?.compactMap { $0 as? URL } ?? []
            let sizes = files.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) }.filter { $0.isRegularFile == true }.map { $0.fileSize ?? 0 }
            return (sizes.count, sizes.reduce(0, +))
        }
    }

    func showBackups() {
        try? FileManager.default.createDirectory(at: backupFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(backupFolder)
    }
}
