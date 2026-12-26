import Contacts
import Foundation

/// In-memory sample address book, used by the tests and by the `--demo` launch argument.
final class DemoBackend: Backend, @unchecked Sendable {
    private struct Entry { var card: CNContact; var account: String; var groups: Set<String> }
    private var accounts: [Account]
    private var entries: [String: Entry] = [:]
    private var notes: [String: String] = [:]
    private let lock = NSLock()
    func note(_ id: String) throws -> String { lock.withLock { notes[id] ?? "" } }
    func setNote(_ note: String, _ id: String) throws { lock.withLock { notes[id] = note.isEmpty ? nil : note } }
    let access = Access.granted
    private var shelf: [Poster] = []
    /// How often each card was saved.
    private(set) var saves: [String: Int] = [:]
    /// The next saves lose the phone numbers and still report success, as the real database once did.
    var savesThatLoseNumbers = 0
    let canUsePosters = true
    func posters(_ ids: [String]?) -> [Poster] { lock.withLock { shelf.filter { ids?.contains($0.contactID) ?? true } } }
    func addPoster(_ poster: Poster) { lock.withLock { shelf.append(poster) } }
    func removePoster(_ id: String) { lock.withLock { shelf.removeAll { $0.id == id } } }
    var defaultAccountID = "icloud"
    func requestAccess() async -> Bool { true }

    init() {
        accounts = [
            Account(id: "icloud", name: "iCloud", isLocal: false, groups: [
                GroupInfo(id: "g1", name: "العائلة", accountID: "icloud"), GroupInfo(id: "g2", name: "العمل", accountID: "icloud")]),
            Account(id: "google", name: "Google", isLocal: false, groups: []),
        ]
        func add(_ given: String, _ family: String, _ phones: [String], _ org: String = "", _ job: String = "",
                 email: String? = nil, account: String = "icloud", groups: Set<String> = [], birthday: (Int, Int)? = nil) {
            let c = CNMutableContact()
            c.givenName = given; c.familyName = family; c.organizationName = org; c.jobTitle = job
            c.phoneNumbers = phones.map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
            if let email { c.emailAddresses = [CNLabeledValue(label: CNLabelWork, value: email as NSString)] }
            if let birthday { c.birthday = DateComponents(calendar: Calendar(identifier: .gregorian), year: 1992, month: birthday.0, day: birthday.1) }
            entries[c.identifier] = Entry(card: c.copy() as! CNContact, account: account, groups: groups)
        }
        add("أحمد", "السالم", ["0550000001"], "شركة النخيل", "مدير مشاريع", email: "ahmad@example.com", groups: ["g2"], birthday: (3, 14))
        add("أحمد", "السالم", ["+966 55 000 0001"], email: "ahmad.personal@example.com", account: "google")
        add("سارة", "العمري", ["0550000002", "0110000002"], "شركة النخيل", "محاسبة", email: "sara@example.com", groups: ["g2"])
        add("خالد", "الحربي", ["0550000003"], "مستشفى الواحة", "طبيب أسنان", birthday: (12, 25))
        add("نورة", "القحطاني", ["0550000004"], groups: ["g1"], birthday: (1, 9))
        add("ريم", "الشهري", ["0550000005"], "مدارس الأفق", "معلمة", email: "reem@example.com")
        add("عبدالله", "الزهراني", ["0550000006"], "مستشفى الواحة", "ممرض", account: "google")
        add("Lina", "Haddad", ["+1 202 555 0107"], "Northwind", "Designer", email: "lina@example.com")
        add("فهد", "الدوسري", [], "مدارس الأفق", email: "fahad@example.com")
        add("هند", "المطيري", ["0550000008"], groups: ["g1"])
        add("ماجد", "العتيبي", ["0550000009"], "Northwind", "مهندس برمجيات", email: "majed@example.com", groups: ["g2"])
        add("", "", ["0110000010"], "صيانة المكيفات")
        add("بدر ", "الغامدي", ["055000011", "0550000011"])
        add("منى", "السبيعي", ["0550000012", "+966550000012"], email: "mona@gmial.com")
        add("تركي", "الشمري", ["966550000013"])
        add("ياسر", "البلوي", ["0550000008"])
        add("", "", ["0550000014"])
        add("سلمان", "العنزي", [])
        if let k = entries.first(where: { $0.value.card.givenName == "سلمان" })?.key {
            let c = entries[k]!.card.mutableCopy() as! CNMutableContact; c.nameSuffix = "المؤسس والرئيس التنفيذي"
            entries[k]?.card = c.copy() as! CNContact
        }
        add("وليد", "الجهني", ["0550000015"], "شركة الريادة", "مدير مبيعات")
        add("أمل", "الحارثي", ["0550000016"], "الجمعية التعاونية", "منسقة")
        add("سعود", "المالكي", ["0550000017"], "جمعية البر", "متطوع")
        if let k = entries.first(where: { $0.value.card.givenName == "سعود" })?.key {
            let c = entries[k]!.card.mutableCopy() as! CNMutableContact
            c.previousFamilyName = "الشمري"; c.phoneticGivenName = "Saud"; c.phoneticFamilyName = "Al-Maliki"
            c.contactRelations = [CNLabeledValue(label: CNLabelContactRelationBrother, value: CNContactRelation(name: "فيصل"))]
            c.dates = [CNLabeledValue(label: CNLabelDateAnniversary, value: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2015, month: 6, day: 20) as NSDateComponents)]
            c.socialProfiles = [CNLabeledValue(label: nil, value: CNSocialProfile(urlString: nil, username: "salman", userIdentifier: nil, service: CNSocialProfileServiceLinkedIn))]
            c.instantMessageAddresses = [CNLabeledValue(label: nil, value: CNInstantMessageAddress(username: "salman_tg", service: "Telegram"))]
            c.nonGregorianBirthday = DateComponents(calendar: Calendar(identifier: .islamicUmmAlQura), year: 1410, month: 9, day: 1)
            entries[k]?.card = c.copy() as! CNContact
            notes[k] = "يحب القهوة"
        }
        for (k, e) in entries {
            let place = ["أحمد": ("الرياض", "السعودية"), "سارة": ("جدة", "السعودية"), "خالد": ("Riyadh", "Saudi Arabia"), "ماجد": ("دبي", "الإمارات")][e.card.givenName]
            if let place, e.account == "icloud" {
                let c = e.card.mutableCopy() as! CNMutableContact, a = CNMutablePostalAddress()
                (a.city, a.country) = place
                c.postalAddresses = [CNLabeledValue(label: CNLabelHome, value: a)]
                if e.card.givenName == "ماجد" { c.phoneNumbers.append(CNLabeledValue(label: CNLabelWork, value: CNPhoneNumber(stringValue: "+971 50 000 0009"))) }
                entries[k]?.card = c.copy() as! CNContact
            }
            if let d = ["أحمد": "المشاريع", "سارة": "المالية", "خالد": "الأسنان"][e.card.givenName], e.account == "icloud" {
                let c = entries[k]!.card.mutableCopy() as! CNMutableContact; c.departmentName = d; entries[k]?.card = c.copy() as! CNContact
            }
            let prefix = ["خالد": "د.", "عبدالله": "د", "ريم": "أ."][e.card.givenName]
            if let prefix { let c = entries[k]!.card.mutableCopy() as! CNMutableContact; c.namePrefix = prefix; entries[k]?.card = c.copy() as! CNContact }
        }
        if !AppLanguage.isArabic { speakEnglish() }
    }

    /// The same people with English names and numbers kept for fiction, so the sample fits the English interface.
    private func speakEnglish() {
        func t(_ s: String) -> String { Self.english[s] ?? s }
        for i in accounts.indices { for j in accounts[i].groups.indices { accounts[i].groups[j].name = t(accounts[i].groups[j].name) } }
        for (k, e) in entries {
            let c = e.card.mutableCopy() as! CNMutableContact
            for path in [\CNMutableContact.namePrefix, \.givenName, \.familyName, \.nameSuffix, \.previousFamilyName, \.organizationName, \.departmentName, \.jobTitle] {
                c[keyPath: path] = t(c[keyPath: path])
            }
            (c.phoneticGivenName, c.phoneticFamilyName) = ("", "")
            c.nonGregorianBirthday = nil
            c.phoneNumbers = c.phoneNumbers.map { $0.settingValue(CNPhoneNumber(stringValue: Self.englishNumber($0.value.stringValue))) }
            c.emailAddresses = c.emailAddresses.map { $0.settingValue(Self.englishEmail($0.value as String, c.givenName) as NSString) }
            c.contactRelations = c.contactRelations.map { $0.settingValue(CNContactRelation(name: t($0.value.name))) }
            c.postalAddresses = c.postalAddresses.map {
                let a = $0.value.mutableCopy() as! CNMutablePostalAddress
                (a.city, a.country) = (t(a.city), t(a.country))
                return $0.settingValue(a)
            }
            entries[k]?.card = c.copy() as! CNContact
            notes[k] = notes[k].map(t)
        }
    }
    private static func englishEmail(_ s: String, _ given: String) -> String {
        guard let at = s.firstIndex(of: "@") else { return s }
        return given.lowercased() + (s.contains(".personal") ? ".personal" : "") + s[at...]
    }
    private static func englishNumber(_ s: String) -> String {
        let digits = s.filter(\.isNumber), end = Int(digits.suffix(2)) ?? 0
        if s.hasPrefix("+1") { return s }
        if digits.hasPrefix("971") { return "+44 20 7946 0009" }
        if digits == "055000011" { return "202 555 01" }
        return String(format: "(202) 555-01%02d", digits.hasPrefix("011") ? end + 30 : end)
    }
    private static let english = [
        "العائلة": "Family", "العمل": "Work", "أحمد": "Daniel", "السالم": "Brooks", "سارة": "Sarah", "العمري": "Bennett", "خالد": "Oliver", "الحربي": "Grant",
        "نورة": "Nora", "القحطاني": "Ellis", "ريم": "Rachel", "الشهري": "Morgan", "عبدالله": "Adam", "الزهراني": "Foster", "فهد": "Felix", "الدوسري": "Turner",
        "هند": "Hannah", "المطيري": "Price", "ماجد": "Marcus", "العتيبي": "Reed", "صيانة المكيفات": "City Plumbing", "بدر ": "Brian ", "الغامدي": "Walsh",
        "منى": "Mona", "السبيعي": "Carter", "تركي": "Theo", "الشمري": "Lawson", "ياسر": "Jasper", "البلوي": "Quinn", "سلمان": "Simon", "العنزي": "Avery",
        "وليد": "William", "الجهني": "Harper", "أمل": "Amelia", "الحارثي": "Stone", "سعود": "Samuel", "المالكي": "Hughes", "فيصل": "Frank",
        "شركة النخيل": "Palm Studio", "مدير مشاريع": "Project Manager", "محاسبة": "Accountant", "مستشفى الواحة": "Oasis Clinic", "طبيب أسنان": "Dentist",
        "مدارس الأفق": "Horizon School", "معلمة": "Teacher", "ممرض": "Nurse", "مهندس برمجيات": "Software Engineer", "المؤسس والرئيس التنفيذي": "Founder and CEO",
        "شركة الريادة": "Summit Partners", "مدير مبيعات": "Sales Manager", "الجمعية التعاونية": "Community Union", "منسقة": "Coordinator", "جمعية البر": "Helping Hands",
        "متطوع": "Volunteer", "يحب القهوة": "Loves coffee", "الرياض": "Boston", "جدة": "Chicago", "دبي": "London", "Riyadh": "Denver",
        "السعودية": "United States", "Saudi Arabia": "United States", "الإمارات": "United Kingdom", "المشاريع": "Projects", "المالية": "Finance", "الأسنان": "Dental",
        "د.": "Dr.", "د": "Dr", "أ.": "Ms.",
    ]

    func load() -> Snapshot {
        lock.withLock {
            Snapshot(accounts: accounts, people: entries.values.map { Person(card: $0.card, accountID: $0.account, groupIDs: $0.groups) })
        }
    }
    func loadAccounts() -> [Account] { lock.withLock { accounts } }
    func fullCards(_ ids: [String]) throws -> [CNContact] {
        if ids.isEmpty { throw Failure("مسند غير صالح") } // Same as the real database.
        return try lock.withLock {
            try ids.map {
                guard let e = entries[$0] else { throw Failure(tr("This contact no longer exists.")) }
                return e.card
            }
        }
    }
    func thumbnail(_ id: String) -> Data? { lock.withLock { entries[id]?.card.thumbnailImageData } }
    func perform(_ changes: [Change]) throws {
        lock.lock(); defer { lock.unlock() }
        // Same refusal as the real database.
        for case .update(let c) in changes where notes[c.identifier] != nil { throw Self.noteRefusal }
        for case .deleteGroup(let id) in changes where entries.contains(where: { $0.value.groups.contains(id) && notes[$0.key] != nil }) { throw Self.noteRefusal }
        let forget = savesThatLoseNumbers > 0
        if forget { savesThatLoseNumbers -= 1 }
        defer {
            if forget {
                for case .update(let c) in changes {
                    guard let card = entries[c.identifier]?.card.mutableCopy() as? CNMutableContact else { continue }
                    card.phoneNumbers = []
                    entries[c.identifier]?.card = card.copy() as! CNContact
                }
            }
        }
        for change in changes {
            switch change {
            case .create(let c, let account): entries[c.identifier] = Entry(card: c.copy() as! CNContact, account: account, groups: [])
            case .update(let c): entries[c.identifier]?.card = c.copy() as! CNContact; saves[c.identifier, default: 0] += 1
            case .delete(let c): entries[c.identifier] = nil
            case .createGroup(let name, let account):
                guard let i = accounts.firstIndex(where: { $0.id == account }) else { continue }
                accounts[i].groups.append(GroupInfo(id: UUID().uuidString, name: name, accountID: account))
            case .renameGroup(let id, let name):
                for i in accounts.indices { for j in accounts[i].groups.indices where accounts[i].groups[j].id == id { accounts[i].groups[j].name = name } }
            case .deleteGroup(let id):
                for i in accounts.indices { accounts[i].groups.removeAll { $0.id == id } }
                for k in entries.keys { entries[k]?.groups.remove(id) }
            case .addMember(let c, let id): entries[c.identifier]?.groups.insert(id)
            case .removeMember(let c, let id): entries[c.identifier]?.groups.remove(id)
            }
        }
    }
}
