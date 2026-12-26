import Contacts
import Foundation

enum IssueKind: String, CaseIterable, Identifiable, Sendable {
    case strayPhone, samePhone, sameEmail, sameName, repeated, phoneFormat, badPhone, badEmail, nameInCompany, noName, spaces, unreachable
    var id: Self { self }

    var title: String {
        switch self {
        case .strayPhone: tr("Number outside the phone field")
        case .samePhone: tr("Same number on more than one card")
        case .sameEmail: tr("Same email on more than one card")
        case .sameName: tr("Same name on more than one card")
        case .repeated: tr("Number or email repeated on one card")
        case .phoneFormat: tr("Number written in a local form")
        case .badPhone: tr("Number that looks wrong")
        case .badEmail: tr("Email that looks wrong")
        case .nameInCompany: tr("Name written in the company field")
        case .noName: tr("Card without a clear name")
        case .spaces: tr("Extra spaces in the name")
        case .unreachable: tr("No way to get in touch")
        }
    }
    var advice: String {
        switch self {
        case .strayPhone: tr("The card has no phone number, but its number is written in a social profile or messaging account. WhatsApp and the call screen look only at the phone field. Repair writes it there and leaves the rest as it is.")
        case .samePhone, .sameEmail: tr("If the cards are for the same person, merge them. If they are for different people, choose who owns the number or email, or ignore this if they share it.")
        case .sameName: tr("If the cards are for the same person, merge them. If only the names are alike, ignore this.")
        case .repeated: tr("The same value is written more than once. One copy stays and the rest go.")
        case .phoneFormat: tr("The number is written in a form the iPhone may not be able to call. Repair writes it in the international form, \u{200E}+966.")
        case .badPhone: tr("The number of digits does not match a valid number. Correct it if you know it, or delete only the number and keep the card.")
        case .badEmail: tr("The email is not written correctly, or its site name has a typo.")
        case .nameInCompany: tr("The card has no person’s name, only a company. Say whether it is a person’s name or really a company.")
        case .noName: tr("There is no name to tell whose card this is.")
        case .spaces: tr("Extra spaces affect sorting and search.")
        case .unreachable: tr("The card has no number, email or address. Add a way to get in touch, or delete it if you no longer need it.")
        }
    }
    var icon: String {
        switch self {
        case .strayPhone: "phone.badge.plus"
        case .samePhone, .sameEmail, .sameName: "person.2"
        case .repeated: "doc.on.doc"
        case .phoneFormat: "globe"
        case .badPhone: "phone.badge.waveform"
        case .badEmail: "envelope.badge"
        case .nameInCompany: "building.2"
        case .noName: "person.fill.questionmark"
        case .spaces: "space"
        case .unreachable: "phone.down"
        }
    }
    var isShared: Bool { self == .samePhone || self == .sameEmail || self == .sameName }
    /// Safe to repair for many cards at once: the result needs no judgement.
    var isSafe: Bool { self == .strayPhone || self == .repeated || self == .phoneFormat || self == .spaces }
}

struct Issue: Identifiable, Sendable {
    let kind: IssueKind
    /// What the cards share, or the faulty text itself.
    let value: String
    let people: [Person]
    /// Holds the cards too, so an ignored case comes back when a new card joins it.
    var id: String { "\(kind.rawValue)|\(value)|\(people.map(\.id).sorted().joined(separator: ","))" }
}

enum Doctor {
    // MARK: Finding

    static func examine(_ data: Snapshot) -> [Issue] {
        var all = data.duplicates.map { Issue(kind: $0.kind, value: $0.value, people: $0.people) }
        for p in data.people.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
            func add(_ kind: IssueKind, _ value: String = "") { all.append(Issue(kind: kind, value: value, people: [p])) }
            let c = p.card
            let phones = c.phoneNumbers.map(\.value.stringValue), emails = c.emailAddresses.map { $0.value as String }
            if Set(phones.map(canonical)).count < phones.count || Set(emails.map { $0.lowercased() }).count < emails.count { add(.repeated) }
            if !strayPhones(c).isEmpty { add(.strayPhone) }
            if phones.contains(where: { repairedPhone($0) != nil }) { add(.phoneFormat) }
            for v in phones where repairedPhone(v) == nil && phoneProblem(v) != nil { add(.badPhone, v) }
            for v in emails where emailProblem(v) { add(.badEmail, v) }
            let names = [c.givenName, c.middleName, c.familyName, c.nickname]
            if names.allSatisfy(\.isEmpty), !p.organization.isEmpty {
                if c.contactType == .person { add(.nameInCompany) }
            } else if !names.joined().contains(where: \.isLetter) { add(.noName) }
            if [c.givenName, c.middleName, c.familyName, c.organizationName].contains(where: { $0 != collapse($0) }) { add(.spaces) }
            if phones.isEmpty, emails.isEmpty, c.urlAddresses.isEmpty, c.postalAddresses.isEmpty, c.socialProfiles.isEmpty,
               c.instantMessageAddresses.isEmpty { add(.unreachable) }
        }
        let order = Dictionary(uniqueKeysWithValues: IssueKind.allCases.enumerated().map { ($1, $0) })
        // The index keeps the alphabetical order inside each kind.
        return all.enumerated().sorted { (order[$0.element.kind]!, $0.offset) < (order[$1.element.kind]!, $1.offset) }.map(\.element)
    }

    /// Numbers written only in a social profile or messaging account, on a card without a phone number. Apps such as WhatsApp leave them there.
    static func strayPhones(_ c: CNContact) -> [String] {
        guard c.phoneNumbers.isEmpty else { return [] }
        var seen = Set<String>()
        return (c.socialProfiles.map(\.value.username) + c.instantMessageAddresses.map(\.value.username)).compactMap { raw in
            let text = raw.filter { !"\u{200E}\u{200F}\u{202A}\u{202C}\u{202D}\u{2066}\u{2069}".contains($0) }.trimmingCharacters(in: .whitespaces)
            guard (9...15).contains(Normalize.digits(text).count), text.allSatisfy({ $0.isNumber || " +()-".contains($0) }), phoneProblem(text) == nil else { return nil }
            let number = Normalize.saudiMobile(text) ?? text
            return seen.insert(canonical(number)).inserted ? number : nil
        }
    }

    /// One spelling for 05x, 9665x and +9665x.
    static func canonical(_ phone: String) -> String {
        let d = Normalize.digits(repairedPhone(phone) ?? phone)
        return d.hasPrefix("0") && d.count >= 9 ? "966" + d.dropFirst() : d
    }

    /// The same number with its country code, when it is clearly a Saudi mobile written in a form phones may not dial.
    static func repairedPhone(_ value: String) -> String? {
        let raw = value.compactMap(\.wholeNumberValue).map(String.init).joined()
        let core: String
        if value.contains("+") {
            if raw.count == 13, raw.hasPrefix("96605") { core = String(raw.dropFirst(4)) }
            else if raw.count == 10, raw.hasPrefix("05") { core = String(raw.dropFirst()) }
            else { return nil }
        } else if raw.count == 12, raw.hasPrefix("9665") { core = String(raw.dropFirst(3)) }
        else if raw.count == 13, raw.hasPrefix("96605") { core = String(raw.dropFirst(4)) }
        else if raw.count == 9, raw.hasPrefix("5") { core = raw }
        else { return nil }
        return "+966" + core
    }

    static func phoneProblem(_ value: String) -> String? {
        // Anything after a pause or extension mark is not part of the number; codes with * or # are left alone.
        if value.contains(where: { "*#".contains($0) }) { return nil }
        let main = value.lowercased().prefix { !",;x".contains($0) }
        if main.contains(where: \.isLetter) { return main.contains("ext") ? nil : tr("Has letters in it") }
        let d = Normalize.digits(String(main))
        if d.count < 3 { return tr("Too short") }
        if d.count > 15 { return tr("Longer than any valid number") }
        if d.hasPrefix("966") {
            let rest = d.dropFirst(3)
            if rest.hasPrefix("5"), rest.count != 9 { return tr("Saudi mobile number with \(rest.count) digits after 966 instead of 9") }
        } else if d.hasPrefix("05"), d.count != 10 { return tr("Saudi mobile number with \(d.count) digits instead of 10") }
        return nil
    }

    private static let domains = [
        "gmail.com": ["gmial.com", "gmai.com", "gamil.com", "gmail.con", "gmail.co", "gmail.cm", "gmil.com", "gnail.com", "gmail.om", "gmaill.com"],
        "hotmail.com": ["hotmial.com", "hotmai.com", "hotmil.com", "hotmail.con", "hotmail.co", "hotmail.cm", "hotmal.com"],
        "yahoo.com": ["yaho.com", "yahoo.con", "yahooo.com"],
        "outlook.com": ["outlok.com", "outlook.con", "outloo.com"],
        "icloud.com": ["iclod.com", "icloud.con", "iclould.com"],
    ]

    private static func looksRight(_ email: String) -> Bool {
        email.wholeMatch(of: /[^\s@,;:<>()]+@[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}/) != nil && !email.contains("..")
    }
    static func emailProblem(_ value: String) -> Bool {
        !looksRight(value) || domains.values.contains { $0.contains(value.lowercased().split(separator: "@").last.map(String.init) ?? "") }
    }
    /// A likely correction, or nil when there is no good guess.
    static func repairedEmail(_ value: String) -> String? {
        var v = value.filter { !$0.isWhitespace && !"\u{200E}\u{200F}\u{202A}\u{202C}<>".contains($0) }
        if v.lowercased().hasPrefix("mailto:") { v = String(v.dropFirst(7)) }
        v = v.replacingOccurrences(of: "،", with: ".").trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
        while v.contains("..") { v = v.replacingOccurrences(of: "..", with: ".") }
        let parts = v.split(separator: "@")
        if parts.count == 2, let right = domains.first(where: { $0.value.contains(parts[1].lowercased()) })?.key { v = parts[0] + "@" + right }
        return v != value && looksRight(v) ? v : nil
    }

    static func collapse(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    // MARK: Repairing

    static func canRepair(_ issue: Issue) -> Bool {
        issue.kind.isSafe || (issue.kind == .badEmail && repairedEmail(issue.value) != nil)
    }

    static func repair(_ kind: IssueKind, _ c: CNMutableContact) {
        switch kind {
        case .strayPhone:
            c.phoneNumbers = strayPhones(c).map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
        case .repeated:
            // Of two spellings of one number, the international one stays.
            let phones = c.phoneNumbers
            var best: [String: String] = [:]
            for v in phones {
                let key = canonical(v.value.stringValue)
                if best[key] == nil || (v.value.stringValue.contains("+") && !v.identifier.isEmpty
                    && phones.first { $0.identifier == best[key] }?.value.stringValue.contains("+") == false) { best[key] = v.identifier }
            }
            c.phoneNumbers = phones.filter { best[canonical($0.value.stringValue)] == $0.identifier }
            var seen = Set<String>()
            c.emailAddresses = c.emailAddresses.filter { seen.insert(($0.value as String).lowercased()).inserted }
        case .phoneFormat:
            c.phoneNumbers = c.phoneNumbers.map { v in
                repairedPhone(v.value.stringValue).map { v.settingValue(CNPhoneNumber(stringValue: $0)) } ?? v
            }
        case .badEmail:
            c.emailAddresses = c.emailAddresses.map { v in
                let old = v.value as String
                return emailProblem(old) ? repairedEmail(old).map { v.settingValue($0 as NSString) } ?? v : v
            }
        case .spaces:
            c.givenName = collapse(c.givenName); c.middleName = collapse(c.middleName)
            c.familyName = collapse(c.familyName); c.organizationName = collapse(c.organizationName)
        default: break
        }
    }

    /// What a repair would turn into what; an empty second half means removed.
    static func preview(_ kind: IssueKind, _ p: Person) -> [(before: String, after: String)] {
        if kind == .strayPhone { return strayPhones(p.card).map { (tr("No number"), $0) } }
        let c = p.card.mutableCopy() as! CNMutableContact
        repair(kind, c)
        var list: [(String, String)] = []
        func compare<T>(_ old: [CNLabeledValue<T>], _ new: [CNLabeledValue<T>], _ text: (T) -> String) {
            for v in old {
                let after = new.first { $0.identifier == v.identifier }.map { text($0.value) } ?? ""
                if after != text(v.value) { list.append((text(v.value), after)) }
            }
        }
        compare(p.card.phoneNumbers, c.phoneNumbers) { $0.stringValue }
        compare(p.card.emailAddresses, c.emailAddresses) { $0 as String }
        for path in [\CNContact.givenName, \.middleName, \.familyName, \.organizationName] where p.card[keyPath: path] != c[keyPath: path] {
            list.append((p.card[keyPath: path], c[keyPath: path]))
        }
        return list
    }

    /// Takes the shared number or address off a card that does not own it.
    static func detach(_ issue: Issue, _ c: CNMutableContact) {
        if issue.kind == .samePhone { c.phoneNumbers.removeAll { Normalize.phoneTail(Normalize.digits($0.value.stringValue)) == issue.value } }
        if issue.kind == .sameEmail { c.emailAddresses.removeAll { ($0.value as String).lowercased() == issue.value } }
    }
}
