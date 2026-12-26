import AddressBook
import Contacts
import OSLog
import Foundation

enum Access { case unknown, granted, denied }

enum Change: @unchecked Sendable {
    case create(CNMutableContact, accountID: String)
    case update(CNMutableContact)
    case delete(CNContact)
    case createGroup(name: String, accountID: String)
    case renameGroup(id: String, name: String)
    case deleteGroup(id: String)
    case addMember(CNContact, groupID: String)
    case removeMember(CNContact, groupID: String)
}

protocol Backend: AnyObject, Sendable {
    var access: Access { get }
    func requestAccess() async -> Bool
    func load() throws -> Snapshot
    /// Accounts and their groups only; much quicker than `load`.
    func loadAccounts() throws -> [Account]
    /// Fresh cards straight from the database, including the full photo. Throws when any is missing.
    func fullCards(_ ids: [String]) throws -> [CNContact]
    func thumbnail(_ id: String) -> Data?
    var canUsePosters: Bool { get }
    /// All posters of the given contacts, or with nil the current one of everybody.
    func posters(_ ids: [String]?) throws -> [Poster]
    func addPoster(_ poster: Poster) throws
    func removePoster(_ id: String) throws
    func perform(_ changes: [Change]) throws
    var defaultAccountID: String { get }
    @MainActor func note(_ id: String) throws -> String
    @MainActor func setNote(_ note: String, _ id: String) throws
}

extension Backend {
    /// What the system answers when another app edits a card that has a note.
    static var noteRefusal: NSError { NSError(domain: NSCocoaErrorDomain, code: 134092) }
    func isNoteRefusal(_ error: Error) -> Bool {
        let e = error as NSError
        return (e.domain == NSCocoaErrorDomain && e.code == 134092) || e.domain == "ABAddressBookErrorDomain"
    }
    func fullCard(_ id: String) throws -> CNContact { try fullCards([id])[0] }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// The system contacts database. iCloud, Google and Exchange sync whatever is saved here to the phone.
final class SystemBackend: Backend, @unchecked Sendable {
    let store = CNContactStore()

    /// Reading and saving take turns. When this app reads contacts while it saves many of them, the save reports success but
    /// numbers can come off their cards: they stay in the database without an owner, and no app shows them.
    /// It happens with separate stores too, so one lock serves the whole app.
    private static let turn = NSRecursiveLock()

    static let listKeys: [CNKeyDescriptor] = [
        CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
    ] + ([
        CNContactIdentifierKey, CNContactTypeKey, CNContactNamePrefixKey, CNContactGivenNameKey, CNContactMiddleNameKey,
        CNContactFamilyNameKey, CNContactNameSuffixKey, CNContactNicknameKey, CNContactOrganizationNameKey,
        CNContactDepartmentNameKey, CNContactJobTitleKey, CNContactPhoneNumbersKey, CNContactEmailAddressesKey,
        CNContactPostalAddressesKey, CNContactUrlAddressesKey, CNContactBirthdayKey, CNContactImageDataAvailableKey,
        CNContactPhoneticGivenNameKey, CNContactPhoneticMiddleNameKey, CNContactPhoneticFamilyNameKey, CNContactPhoneticOrganizationNameKey,
        CNContactPreviousFamilyNameKey, CNContactNonGregorianBirthdayKey, CNContactRelationsKey, CNContactSocialProfilesKey, CNContactInstantMessageAddressesKey, CNContactDatesKey,
    ] as [NSString])
    static let fullKeys = listKeys + [
        CNContactVCardSerialization.descriptorForRequiredKeys(), CNContactImageDataKey as NSString, CNContactThumbnailImageDataKey as NSString]

    var access: Access {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized: .granted
        case .notDetermined: .unknown
        default: .denied
        }
    }
    func requestAccess() async -> Bool { (try? await store.requestAccess(for: .contacts)) ?? false }
    var defaultAccountID: String { store.defaultContainerIdentifier() }
    var canUsePosters: Bool { PosterStore.available }
    func posters(_ ids: [String]?) throws -> [Poster] { try PosterStore.read(ids) }
    func addPoster(_ poster: Poster) throws { try PosterStore.add(poster) }
    func removePoster(_ id: String) throws { try PosterStore.remove(id) }
    func note(_ id: String) throws -> String { try ContactsApp.note(id) }
    func setNote(_ note: String, _ id: String) throws { try ContactsApp.setNote(note, id) }

    private func cards(_ predicate: NSPredicate, _ keys: [CNKeyDescriptor]) throws -> [CNContact] {
        let request = CNContactFetchRequest(keysToFetch: keys)
        request.predicate = predicate
        // Linked cards stay separate so each edit lands in exactly one account.
        request.unifyResults = false
        return try Self.turn.withLock {
            var list: [CNContact] = []
            try store.enumerateContacts(with: request) { c, _ in list.append(c) }
            return list
        }
    }

    func loadAccounts() throws -> [Account] {
        try Self.turn.withLock {
            try store.containers(matching: nil).map { c in
                let groups = try store.groups(matching: CNGroup.predicateForGroupsInContainer(withIdentifier: c.identifier))
                return Account(id: c.identifier, name: Self.title(c), isLocal: c.type == .local,
                               groups: groups.map { GroupInfo(id: $0.identifier, name: $0.name, accountID: c.identifier) })
            }
        }
    }

    func load() throws -> Snapshot { try Self.turn.withLock { try read() } }
    private func read() throws -> Snapshot {
        // Photos are left out here and read one by one as they scroll into view: with thousands of cards they dominate.
        let clock = ContinuousClock(), start = clock.now
        var data = Snapshot(accounts: try loadAccounts())
        for account in data.accounts {
            var membership: [String: Set<String>] = [:]
            for g in account.groups {
                for m in try cards(CNContact.predicateForContactsInGroup(withIdentifier: g.id), [CNContactIdentifierKey as NSString]) {
                    membership[m.identifier, default: []].insert(g.id)
                }
            }
            let groupsDone = start.duration(to: clock.now)
            let list = try cards(CNContact.predicateForContactsInContainer(withIdentifier: account.id), Self.listKeys)
            let cardsDone = start.duration(to: clock.now)
            defer { Self.log.notice("load groups \(groupsDone.description, privacy: .public) cards \(cardsDone.description, privacy: .public) end \(start.duration(to: clock.now).description, privacy: .public)") }
            data.people += list
                .map { Person(card: $0, accountID: account.id, groupIDs: membership[$0.identifier] ?? []) }
        }
        return data
    }

    private static func title(_ c: CNContainer) -> String {
        let generic = ["", "card", "contacts", "address book"].contains(c.name.lowercased())
        return switch c.type {
        case .local: tr("On This Mac Only")
        case .exchange: generic ? "Exchange" : c.name
        case .cardDAV: generic ? "iCloud" : c.name
        default: generic ? tr("Other Account") : c.name
        }
    }

    func fullCards(_ ids: [String]) throws -> [CNContact] {
        let found = Dictionary(try cards(CNContact.predicateForContacts(withIdentifiers: ids), Self.fullKeys)
            .map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
        return try ids.map {
            guard let card = found[$0] else { throw Failure(tr("This contact no longer exists. It may have been deleted on another device.")) }
            return card
        }
    }

    func thumbnail(_ id: String) -> Data? {
        (try? cards(CNContact.predicateForContacts(withIdentifiers: [id]), [CNContactThumbnailImageDataKey as NSString]))?
            .first { $0.identifier == id }?.thumbnailImageData
    }

    private func group(_ id: String) throws -> CNGroup {
        guard let g = try store.groups(matching: CNGroup.predicateForGroups(withIdentifiers: [id])).first
        else { throw Failure(tr("This group no longer exists.")) }
        return g
    }

    func perform(_ changes: [Change]) throws { try Self.turn.withLock { try save(changes) } }
    private func save(_ changes: [Change]) throws {
        let request = CNSaveRequest()
        var removals: [(card: CNContact, groupID: String)] = []
        for change in changes {
            switch change {
            case .create(let c, let account): request.add(c, toContainerWithIdentifier: account)
            case .update(let c): request.update(c)
            case .delete(let c): request.delete(c.mutableCopy() as! CNMutableContact)
            case .createGroup(let name, let account):
                let g = CNMutableGroup(); g.name = name
                request.add(g, toContainerWithIdentifier: account)
            case .renameGroup(let id, let name):
                let g = try group(id).mutableCopy() as! CNMutableGroup; g.name = name
                request.update(g)
            case .deleteGroup(let id): request.delete(try group(id).mutableCopy() as! CNMutableGroup)
            case .addMember(let c, let id): request.addMember(c, to: try group(id))
            case .removeMember(let c, let id): removals.append((c, id))
            }
        }
        if removals.count < changes.count { try store.execute(request) }
        for (id, list) in Dictionary(grouping: removals, by: \.groupID) { try remove(list.map(\.card), fromGroup: id) }
    }

    private static let log = Logger(subsystem: "io.github.jabaliov.contacty", category: "store")

    /// `CNSaveRequest.removeMember` reports success on macOS but leaves the card in the group,
    /// so the removal goes through AddressBook, which shares the same database and identifiers.
    private func remove(_ list: [CNContact], fromGroup id: String) throws {
        let ids = Set(list.map(\.identifier))
        if let book = ABAddressBook() as ABAddressBook?, let group = book.record(forUniqueId: id) as? ABGroup {
            for card in ids {
                if let person = book.record(forUniqueId: card) as? ABPerson { group.removeMember(person) }
            }
            try book.saveAndReturnError()
            if try settled(ids, outOf: id) { Self.log.notice("removed with AddressBook"); return }
        }
        let request = CNSaveRequest()
        let target = try group(id)
        for card in list { request.removeMember(card, from: target) }
        try store.execute(request)
        guard try settled(ids, outOf: id) else { throw Failure(tr("The system did not allow removing the card from the group. Remove it in the Contacts app.")) }
        Self.log.notice("removed with Contacts")
    }

    private func settled(_ ids: Set<String>, outOf group: String) throws -> Bool {
        for _ in 0..<15 {
            let members = try cards(CNContact.predicateForContactsInGroup(withIdentifier: group), [CNContactIdentifierKey as NSString])
            if ids.isDisjoint(with: members.map(\.identifier)) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }
}
