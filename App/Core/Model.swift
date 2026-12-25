import Contacts
import Foundation

struct GroupInfo: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    let accountID: String
}

struct Account: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    /// Contacts stored only on this Mac never reach the phone.
    let isLocal: Bool
    var groups: [GroupInfo]
}

struct Person: Identifiable, @unchecked Sendable {
    let id: String
    let card: CNContact
    let accountID: String
    var groupIDs: Set<String>
    let name: String
    let organization: String
    let searchText: String
    let phoneKeys: [String]
    let hasPhoto: Bool

    init(card: CNContact, accountID: String, groupIDs: Set<String>) {
        id = card.identifier
        self.card = card
        self.accountID = accountID
        self.groupIDs = groupIDs
        organization = card.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = [card.namePrefix, card.givenName, card.middleName, card.familyName, card.nameSuffix]
            .filter { !$0.isEmpty }.joined(separator: " ")
        let fallback = [card.nickname, organization, card.phoneNumbers.first?.value.stringValue ?? "",
                        card.emailAddresses.first.map { $0.value as String } ?? ""].first { !$0.isEmpty }
        name = full.isEmpty ? (fallback ?? tr("No Name")) : full
        phoneKeys = card.phoneNumbers.map { Normalize.digits($0.value.stringValue) }
        hasPhoto = (card.isKeyAvailable(CNContactImageDataKey) && card.imageData != nil)
            || (card.isKeyAvailable(CNContactImageDataAvailableKey) && card.imageDataAvailable)
        let places = card.postalAddresses.flatMap { [$0.value.city, $0.value.country, $0.value.street] }
        searchText = Normalize.text(([full, card.nickname, organization, card.departmentName, card.jobTitle]
            + card.emailAddresses.map { $0.value as String } + card.contactRelations.map(\.value.name) + places).joined(separator: " "))
    }

    var hasPhone: Bool { !card.phoneNumbers.isEmpty }
    var hasEmail: Bool { !card.emailAddresses.isEmpty }
    var initials: String {
        let letters = [card.givenName, card.familyName]
            .map { String($0.drop { !$0.isLetter }) }
            .map { $0.hasPrefix("ال") && $0.count > 3 ? String($0.dropFirst(2)) : $0 }.compactMap(\.first)
        // A zero-width non-joiner keeps Arabic initials from fusing together.
        return letters.isEmpty ? String(name.first(where: \.isLetter) ?? "#") : letters.map(String.init).joined(separator: "\u{200C}")
    }
    /// How much information the card holds; used to pick the best card in a merge.
    var richness: Int {
        card.phoneNumbers.count + card.emailAddresses.count + card.postalAddresses.count + card.urlAddresses.count
            + [card.givenName, card.familyName, organization, card.jobTitle, card.nickname].filter { !$0.isEmpty }.count
            + (hasPhoto ? 2 : 0) + (card.birthday == nil ? 0 : 1)
    }
    var subtitle: String {
        let work = [card.jobTitle, organization].filter { !$0.isEmpty && $0 != name }.joined(separator: " · ")
        if !work.isEmpty { return work }
        if let phone = card.phoneNumbers.first?.value.stringValue, phone != name { return "\u{2066}\(phone)\u{2069}" }
        return card.emailAddresses.first.map { $0.value as String } ?? ""
    }
}

enum Normalize {
    /// Folds Arabic letter variants, diacritics and case so that search is forgiving.
    static func text(_ value: String) -> String {
        var out = ""
        for c in value.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).unicodeScalars {
            switch c {
            case "أ", "إ", "آ", "ٱ": out += "ا"
            case "ة": out += "ه"
            case "ى": out += "ي"
            case "ؤ": out += "و"
            case "ئ": out += "ي"
            case "ـ", "\u{200C}", "\u{200E}", "\u{200F}": break
            default:
                if (0x064B...0x065F).contains(c.value) { break }
                out.unicodeScalars.append(c)
            }
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// ASCII digits only; understands Arabic-Indic numerals.
    static func digits(_ value: String) -> String {
        let d = value.compactMap { $0.wholeNumberValue }.filter { $0 < 10 }.map(String.init).joined()
        return d.hasPrefix("00") ? String(d.dropFirst(2)) : d
    }

    /// Comparable tail of a number, so 05x and +9665x are the same phone.
    static func phoneTail(_ digits: String) -> String? {
        digits.count >= 7 ? String(digits.suffix(9)) : nil
    }

    /// What is left of an international number without its country code, so +966 55… also finds a card that says 055….
    /// Empty unless the text is clearly international: with + or 00, or too long to be a local number.
    static func withoutCode(_ value: String) -> [String] {
        let d = digits(value), typed = value.compactMap(\.wholeNumberValue).prefix(2)
        guard value.contains("+") || typed == [0, 0] || d.count >= 11, !d.hasPrefix("0") else { return [] }
        return (1...3).compactMap { n in
            guard PhoneCode.regions[String(d.prefix(n))] != nil else { return nil }
            let rest = String(d.dropFirst(n).drop { $0 == "0" })
            return rest.count >= 5 ? rest : nil
        }
    }

    /// International form of a Saudi mobile number, or nil when it is anything else or already international.
    static func saudiMobile(_ value: String) -> String? {
        if value.trimmingCharacters(in: .whitespaces).hasPrefix("+") { return nil }
        let d = digits(value)
        let core: String
        if d.count == 10, d.hasPrefix("05") { core = String(d.dropFirst()) }
        else if d.count == 9, d.hasPrefix("5") { core = d }
        else if d.count == 12, d.hasPrefix("9665") { core = String(d.dropFirst(3)) }
        else { return nil }
        return "+966" + core
    }
}

enum Scope: Hashable {
    case all, ungrouped, noPhone, birthdays, issues
    case account(String)
    case group(String)
    case company(String)
    /// Companies whose name starts with the same word, like every "جمعية".
    case kind(String)
    /// Inside a company. A nil department or job means any; an empty one means none.
    case place(company: String, department: String?, job: String?)
}

/// Companies sorted by the first word of their name, then each company's departments and job titles.
struct CompanyKind: Identifiable, Hashable {
    static let others = ""
    let id: String
    let name: String
    let companies: [CompanyNode]
    var count: Int { companies.reduce(0) { $0 + $1.company.count } }
}

struct CompanyNode: Identifiable, Hashable {
    let company: Company
    let departments: [Unit]
    /// Job titles of people with no department.
    let jobs: [Company]
    var id: String { company.id }
    var isEmpty: Bool { departments.isEmpty && jobs.isEmpty }
}

struct Unit: Identifiable, Hashable {
    let department: Company
    let jobs: [Company]
    var id: String { department.id }
}

enum Kinds {
    /// The first word, with "ال" set aside so "الجمعية" and "جمعية" sort together.
    static func key(_ company: String) -> String {
        guard let first = Normalize.text(company).split(separator: " ").first.map(String.init) else { return "" }
        return first.hasPrefix("ال") && first.count > 3 ? String(first.dropFirst(2)) : first
    }
    static func firstWord(_ company: String) -> String {
        let w = company.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? company
        return w.hasPrefix("ال") && w.count > 3 ? String(w.dropFirst(2)) : w
    }
}

enum SortKey: String, CaseIterable, Identifiable {
    case given, family, company
    var id: Self { self }
    var title: String {
        switch self {
        case .given: tr("First Name")
        case .family: tr("Last Name")
        case .company: tr("Company")
        }
    }
}

enum Condition: String, CaseIterable, Identifiable {
    case phone, noPhone, manyPhones, email, noEmail, photo, noPhoto, company, noCompany, birthday, address, website, social
    var id: Self { self }
    var title: String {
        switch self {
        case .phone: tr("Has Phone Number")
        case .noPhone: tr("No Phone Number")
        case .manyPhones: tr("More Than One Number")
        case .email: tr("Has Email")
        case .noEmail: tr("No Email")
        case .photo: tr("Has Photo")
        case .noPhoto: tr("No Photo")
        case .company: tr("Has Company")
        case .noCompany: tr("No Company")
        case .birthday: tr("Has Birthday")
        case .address: tr("Has Address")
        case .website: tr("Has Website")
        case .social: tr("Has Social Profile")
        }
    }
    func matches(_ p: Person) -> Bool {
        switch self {
        case .phone: p.hasPhone
        case .noPhone: !p.hasPhone
        case .manyPhones: p.card.phoneNumbers.count > 1
        case .email: p.hasEmail
        case .noEmail: !p.hasEmail
        case .photo: p.hasPhoto
        case .noPhoto: !p.hasPhoto
        case .company: !p.organization.isEmpty
        case .noCompany: p.organization.isEmpty
        case .birthday: p.card.birthday != nil
        case .address: !p.card.postalAddresses.isEmpty
        case .website: !p.card.urlAddresses.isEmpty
        case .social: !p.card.socialProfiles.isEmpty || !p.card.instantMessageAddresses.isEmpty
        }
    }
}

struct Company: Identifiable, Hashable {
    let id: String
    let name: String
    let count: Int
}

/// Fields whose values are shared between cards, so one value can be changed on all of them at once.
enum ValueField: String, CaseIterable, Identifiable, Sendable {
    case prefix, suffix, company, job, department, city, region, country
    var id: Self { self }
    var title: String {
        switch self {
        case .prefix: tr("Prefix")
        case .suffix: tr("Suffix")
        case .company: tr("Company")
        case .job: tr("Job Title")
        case .department: tr("Department")
        case .city: tr("City")
        case .region: tr("State")
        case .country: tr("Country")
        }
    }
    /// Spellings that count as the same value.
    func key(_ s: String) -> String { self == .prefix || self == .suffix ? Snapshot.prefixKey(s) : Normalize.text(s) }

    func values(_ c: CNContact) -> [String] {
        let raw: [String] = switch self {
        case .prefix: [c.namePrefix]
        case .suffix: [c.nameSuffix]
        case .company: [c.organizationName]
        case .job: [c.jobTitle]
        case .department: [c.departmentName]
        case .city: c.postalAddresses.map(\.value.city)
        case .region: c.postalAddresses.map(\.value.state)
        case .country: c.postalAddresses.map(\.value.country)
        }
        return raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !key($0).isEmpty }
    }
    var addressPath: ReferenceWritableKeyPath<CNMutablePostalAddress, String>? {
        switch self {
        case .city: \.city
        case .region: \.state
        case .country: \.country
        default: nil
        }
    }

    /// Writes `new` on the card whatever it held before; an empty `new` clears the field.
    /// Address fields go into the first address, or a new home address when the card has none.
    func set(_ c: CNMutableContact, to new: String) {
        switch self {
        case .prefix: c.namePrefix = new
        case .suffix: c.nameSuffix = new
        case .company: c.organizationName = new
        case .job: c.jobTitle = new
        case .department: c.departmentName = new
        case .city, .region, .country:
            let path = addressPath!
            if let first = c.postalAddresses.first, let a = first.value.mutableCopy() as? CNMutablePostalAddress {
                a[keyPath: path] = new
                c.postalAddresses[0] = first.settingValue(a)
            } else if !new.isEmpty {
                let a = CNMutablePostalAddress()
                a[keyPath: path] = new
                c.postalAddresses = [CNLabeledValue(label: CNLabelHome, value: a)]
            }
        }
    }

    func holds(_ c: CNContact, _ key: String) -> Bool { values(c).contains { self.key($0) == key } }

    /// Writes `new` wherever the card holds the value; an empty `new` clears it.
    func replace(_ c: CNMutableContact, _ key: String, with new: String) {
        func swap(_ s: String) -> String { self.key(s) == key ? new : s }
        switch self {
        case .prefix: c.namePrefix = swap(c.namePrefix)
        case .suffix: c.nameSuffix = swap(c.nameSuffix)
        case .company: c.organizationName = swap(c.organizationName)
        case .job: c.jobTitle = swap(c.jobTitle)
        case .department: c.departmentName = swap(c.departmentName)
        case .city, .region, .country:
            let path = addressPath!
            c.postalAddresses = c.postalAddresses.map { v in
                guard let a = v.value.mutableCopy() as? CNMutablePostalAddress, self.key(a[keyPath: path]) == key else { return v }
                a[keyPath: path] = new
                return v.settingValue(a)
            }
        }
    }
}

/// Country calling codes, for filtering numbers by country.
enum PhoneCode {
    static let regions: [String: String] = [
        "1": "US", "7": "RU", "20": "EG", "27": "ZA", "30": "GR", "31": "NL", "32": "BE", "33": "FR", "34": "ES", "36": "HU", "39": "IT", "40": "RO",
        "41": "CH", "43": "AT", "44": "GB", "45": "DK", "46": "SE", "47": "NO", "48": "PL", "49": "DE", "51": "PE", "52": "MX", "54": "AR", "55": "BR",
        "56": "CL", "57": "CO", "60": "MY", "61": "AU", "62": "ID", "63": "PH", "64": "NZ", "65": "SG", "66": "TH", "81": "JP", "82": "KR", "84": "VN",
        "86": "CN", "90": "TR", "91": "IN", "92": "PK", "93": "AF", "94": "LK", "95": "MM", "98": "IR", "211": "SS", "212": "MA", "213": "DZ", "216": "TN",
        "218": "LY", "221": "SN", "222": "MR", "223": "ML", "225": "CI", "227": "NE", "233": "GH", "234": "NG", "235": "TD", "237": "CM", "249": "SD", "250": "RW",
        "251": "ET", "252": "SO", "253": "DJ", "254": "KE", "255": "TZ", "256": "UG", "260": "ZM", "263": "ZW", "269": "KM", "291": "ER", "351": "PT", "352": "LU",
        "353": "IE", "354": "IS", "355": "AL", "356": "MT", "357": "CY", "358": "FI", "359": "BG", "370": "LT", "371": "LV", "372": "EE", "374": "AM", "380": "UA",
        "381": "RS", "385": "HR", "386": "SI", "387": "BA", "420": "CZ", "421": "SK", "852": "HK", "880": "BD", "886": "TW", "960": "MV", "961": "LB", "962": "JO",
        "963": "SY", "964": "IQ", "965": "KW", "966": "SA", "967": "YE", "968": "OM", "970": "PS", "971": "AE", "973": "BH", "974": "QA", "977": "NP", "992": "TJ",
        "993": "TM", "994": "AZ", "995": "GE", "996": "KG", "998": "UZ",
    ]
    /// The country's name in the app's language.
    static func name(_ digits: String) -> String? {
        if digits == "1" { return tr("United States and Canada") }
        return regions[digits].flatMap { Locale.app.localizedString(forRegionCode: $0) }
    }
    static let local = "local"

    /// Numbers written without a code, like 05x, are taken as Saudi. Short service numbers have no country.
    static func of(_ number: String) -> String {
        let raw = number.compactMap(\.wholeNumberValue).filter { $0 < 10 }.map(String.init).joined()
        let international = number.trimmingCharacters(in: .whitespaces).hasPrefix("+") || raw.hasPrefix("00")
        let d = Normalize.digits(number)
        if international {
            for n in [3, 2, 1] where d.count > n && regions[String(d.prefix(n))] != nil { return "+" + d.prefix(n) }
            return d.count > 3 ? "+" + d.prefix(3) : local
        }
        if Doctor.repairedPhone(number) != nil || (d.hasPrefix("0") && (9...10).contains(d.count)) { return "+966" }
        return local
    }
    static func title(_ code: String) -> String {
        code == local ? tr("Short numbers or no code") : "\(name(String(code.dropFirst())) ?? tr("Code"))  \u{2066}\(code)\u{2069}"
    }
}

/// What the list can be narrowed down by, besides the conditions.
enum Facet: Hashable, Identifiable, Sendable {
    case code
    case field(ValueField)
    static let all: [Facet] = [.code, .field(.city), .field(.region), .field(.country), .field(.prefix), .field(.suffix), .field(.job), .field(.department)]
    var id: String { if case .field(let f) = self { f.rawValue } else { "phone_code" } }
    var title: String { if case .field(let f) = self { f.title } else { tr("Country Code") } }
    func key(_ s: String) -> String { if case .field(let f) = self { f.key(s) } else { s } }
    func values(_ c: CNContact) -> [String] {
        if case .field(let f) = self { return f.values(c) }
        return c.phoneNumbers.map { PhoneCode.of($0.value.stringValue) }
    }
    /// An empty `value` means: cards without one.
    func matches(_ c: CNContact, _ value: String) -> Bool {
        let mine = values(c).map(key)
        return value.isEmpty ? mine.isEmpty : mine.contains(key(value))
    }
}

struct DuplicateSet: Identifiable {
    let kind: IssueKind
    let value: String
    let people: [Person]
    var id: String { kind.rawValue + value }
}

struct Snapshot: Sendable {
    var accounts: [Account] = []
    var people: [Person] = []

    /// `prefix`: nil shows everyone, an empty string those without a prefix.
    func people(in scope: Scope, query: String = "", conditions: Set<Condition> = [], sort: SortKey = .given,
                descending: Bool = false, prefix: String? = nil, facets: [Facet: String] = [:]) -> [Person] {
        var facets = facets
        if let prefix { facets[.field(.prefix)] = prefix }
        let text = Normalize.text(query)
        let words = text.split(separator: " ")
        // Digits only count as a phone search when the query looks like a number.
        let number = query.contains(where: \.isLetter) ? "" : Normalize.digits(query)
        let tail = number.hasPrefix("0") ? String(number.drop { $0 == "0" }) : number
        let national = number.isEmpty ? [] : Normalize.withoutCode(query)
        let kindOf: [String: String] = if case .kind = scope {
            Dictionary(uniqueKeysWithValues: companyTree.flatMap { k in k.companies.map { ($0.id, k.id) } })
        } else { [:] }
        var result = people.filter { p in
            let inScope = switch scope {
            case .all, .issues: true
            case .ungrouped: p.groupIDs.isEmpty
            case .noPhone: !p.hasPhone
            case .birthdays: p.card.birthday?.month != nil && p.card.birthday?.day != nil
            case .account(let id): p.accountID == id
            case .group(let id): p.groupIDs.contains(id)
            case .company(let id): !p.organization.isEmpty && Normalize.text(p.organization) == id
            case .kind(let id): !p.organization.isEmpty && kindOf[Normalize.text(p.organization)] == id
            case .place(let company, let department, let job):
                !p.organization.isEmpty && Normalize.text(p.organization) == company
                    && department.map { ValueField.department.key(p.card.departmentName) == $0 } ?? true
                    && job.map { ValueField.job.key(p.card.jobTitle) == $0 } ?? true
            }
            guard inScope, conditions.allSatisfy({ $0.matches(p) }) else { return false }
            if !facets.allSatisfy({ $0.key.matches(p.card, $0.value) }) { return false }
            if words.isEmpty { return true }
            return words.allSatisfy { p.searchText.contains($0) }
                || (!tail.isEmpty && p.phoneKeys.contains { $0.contains(tail) })
                || (!national.isEmpty && p.phoneKeys.contains { key in
                    let local = key.drop { $0 == "0" }
                    return national.contains { local.hasPrefix($0) }
                })
        }
        if scope == .birthdays {
            result.sort { Self.daysUntilBirthday($0) < Self.daysUntilBirthday($1) }
            return result
        }
        func key(_ p: Person) -> String {
            let k = switch sort {
            case .given: p.name
            case .family: p.card.familyName
            case .company: p.organization
            }
            return k
        }
        result.sort {
            let a = key($0), b = key($1)
            if a.isEmpty != b.isEmpty { return b.isEmpty }
            let order = a.localizedStandardCompare(b)
            if order == .orderedSame { return $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return descending ? order == .orderedDescending : order == .orderedAscending
        }
        return result
    }

    static func daysUntilBirthday(_ p: Person, from today: Date = .now) -> Int {
        guard let b = p.card.birthday, let month = b.month, let day = b.day else { return .max }
        let cal = Calendar(identifier: .gregorian)
        let start = cal.startOfDay(for: today)
        if cal.component(.month, from: start) == month, cal.component(.day, from: start) == day { return 0 }
        guard let next = cal.nextDate(after: start, matching: DateComponents(month: month, day: day),
                                      matchingPolicy: .nextTime) else { return .max }
        return cal.dateComponents([.day], from: start, to: next).day ?? .max
    }

    var companies: [Company] {
        Dictionary(grouping: people.filter { !$0.organization.isEmpty }) { Normalize.text($0.organization) }
            .map { key, list in
                let names = Dictionary(grouping: list, by: \.organization)
                let best = names.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
                return Company(id: key, name: best, count: list.count)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var companyTree: [CompanyKind] {
        let byCompany = Dictionary(grouping: people.filter { !$0.organization.isEmpty }) { Normalize.text($0.organization) }
        func values(_ list: [Person], _ f: ValueField) -> [Company] {
            let one = { (p: Person) in f.values(p.card).first ?? "" }
            return Dictionary(grouping: list.filter { !f.key(one($0)).isEmpty }) { f.key(one($0)) }
                .map { key, list in
                    let best = Dictionary(grouping: list, by: one).max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
                    return Company(id: key, name: best, count: list.count)
                }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        let nodes = companies.map { c in
            let list = byCompany[c.id] ?? []
            let departments = values(list, .department).map { d in
                Unit(department: d, jobs: values(list.filter { ValueField.department.key($0.card.departmentName) == d.id }, .job))
            }
            return CompanyNode(company: c, departments: departments,
                               jobs: values(list.filter { ValueField.department.key($0.card.departmentName).isEmpty }, .job))
        }
        let grouped = Dictionary(grouping: nodes) { Kinds.key($0.company.name) }
        var kinds: [CompanyKind] = [], others: [CompanyNode] = []
        for (key, list) in grouped {
            // A word that starts one company only is not a kind.
            guard list.count > 1, !key.isEmpty else { others += list; continue }
            let name = Dictionary(grouping: list) { Kinds.firstWord($0.company.name) }.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }!.key
            kinds.append(CompanyKind(id: key, name: name, companies: list))
        }
        kinds.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let order: (CompanyNode, CompanyNode) -> Bool = { $0.company.name.localizedStandardCompare($1.company.name) == .orderedAscending }
        if !others.isEmpty { kinds.append(CompanyKind(id: CompanyKind.others, name: kinds.isEmpty ? tr("All Companies") : tr("Other Companies"), companies: others.sorted(by: order))) }
        return kinds
    }

    /// "د." and "د" are the same prefix.
    static func prefixKey(_ s: String) -> String { Normalize.text(s).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }

    var prefixes: [Company] { values(ValueField.prefix) }

    func values(_ facet: Facet) -> [Company] {
        if case .field(let f) = facet { return values(f) }
        var cards: [String: Int] = [:]
        for p in people { for k in Set(facet.values(p.card)) { cards[k, default: 0] += 1 } }
        return cards.map { Company(id: $0.key, name: PhoneCode.title($0.key), count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.id < $1.id }
    }

    /// Values of a field in use, most used first, each under its most common spelling.
    func values(_ field: ValueField) -> [Company] {
        var spellings: [String: [String: Int]] = [:], cards: [String: Int] = [:]
        for p in people {
            let mine = field.values(p.card)
            for v in mine { spellings[field.key(v), default: [:]][v, default: 0] += 1 }
            for k in Set(mine.map(field.key)) { cards[k, default: 0] += 1 }
        }
        return spellings.map { key, names in
            Company(id: key, name: names.max { ($0.value, $1.key) < ($1.value, $0.key) }!.key, count: cards[key] ?? 0)
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var duplicates: [DuplicateSet] {
        var found: [DuplicateSet] = []
        var seen = Set<Set<String>>()
        func collect(_ kind: IssueKind, _ keys: (Person) -> [String]) {
            var buckets: [String: [Person]] = [:]
            for p in people { for k in Set(keys(p)) { buckets[k, default: []].append(p) } }
            for (key, list) in buckets.sorted(by: { $0.key < $1.key }) where list.count > 1 {
                let ids = Set(list.map(\.id))
                if seen.contains(where: { ids.isSubset(of: $0) }) { continue }
                seen.insert(ids)
                found.append(DuplicateSet(kind: kind, value: key, people: list.sorted { $0.richness > $1.richness }))
            }
        }
        collect(.samePhone) { $0.phoneKeys.compactMap(Normalize.phoneTail) }
        collect(.sameEmail) { $0.card.emailAddresses.map { ($0.value as String).lowercased() } }
        collect(.sameName) { $0.card.givenName.isEmpty && $0.card.familyName.isEmpty ? [] : [Normalize.text($0.name)] }
        return found
    }

    /// Mirrors a saved change, so the window is right at once without reading thousands of cards again.
    /// New groups get their identifier from the database and are read separately.
    mutating func apply(_ changes: [Change]) {
        var index = Dictionary(people.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        var deleted = Set<String>()
        for change in changes {
            switch change {
            case .create(let c, let account):
                index[c.identifier] = people.count
                people.append(Person(card: c.copy() as! CNContact, accountID: account, groupIDs: []))
            case .update(let c):
                guard let i = index[c.identifier] else { continue }
                people[i] = Person(card: c.copy() as! CNContact, accountID: people[i].accountID, groupIDs: people[i].groupIDs)
            case .delete(let c): deleted.insert(c.identifier)
            case .createGroup: break
            case .renameGroup(let id, let name):
                for i in accounts.indices { for j in accounts[i].groups.indices where accounts[i].groups[j].id == id { accounts[i].groups[j].name = name } }
            case .deleteGroup(let id):
                for i in accounts.indices { accounts[i].groups.removeAll { $0.id == id } }
                for i in people.indices { people[i].groupIDs.remove(id) }
            case .addMember(let c, let id): if let i = index[c.identifier] { people[i].groupIDs.insert(id) }
            case .removeMember(let c, let id): if let i = index[c.identifier] { people[i].groupIDs.remove(id) }
            }
        }
        if !deleted.isEmpty { people.removeAll { deleted.contains($0.id) } }
        sortGroups()
    }

    mutating func sortGroups() {
        for i in accounts.indices { accounts[i].groups.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    }

    func group(_ id: String) -> GroupInfo? { accounts.lazy.flatMap(\.groups).first { $0.id == id } }
    func account(_ id: String) -> Account? { accounts.first { $0.id == id } }
}

struct PersonName: Hashable {
    var prefix = "", given = "", middle = "", family = "", suffix = ""
    var isEmpty: Bool { [given, middle, family].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }
    var full: String { [prefix, given, middle, family, suffix].filter { !$0.isEmpty }.joined(separator: " ") }

    init(_ c: CNContact) {
        prefix = c.namePrefix; given = c.givenName; middle = c.middleName; family = c.familyName; suffix = c.nameSuffix
    }
    init(given: String) { self.given = given }

    func apply(to c: CNMutableContact) {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        c.namePrefix = clean(prefix); c.givenName = clean(given); c.middleName = clean(middle)
        c.familyName = clean(family); c.nameSuffix = clean(suffix)
    }
}

enum Merger {
    /// Copies everything missing from `others` into `target`. Nothing already on the card is replaced.
    /// Where both cards hold a different value in a field that takes only one, the other value is kept
    /// as a labelled entry on the card, so no information disappears. Running it twice adds nothing.
    static func merge(_ others: [CNContact], into target: CNMutableContact) {
        for o in others {
            func extra(_ label: String, _ value: String) {
                guard !value.isEmpty, !target.contactRelations.contains(where: { Normalize.text($0.value.name) == Normalize.text(value) }) else { return }
                target.contactRelations.append(CNLabeledValue(label: label, value: CNContactRelation(name: value)))
            }
            func fill(_ path: ReferenceWritableKeyPath<CNMutableContact, String>, _ value: String, _ label: String) {
                if target[keyPath: path].isEmpty { target[keyPath: path] = value }
                else if Normalize.text(target[keyPath: path]) != Normalize.text(value) { extra(label, value) }
            }
            let name = PersonName(o)
            if PersonName(target).isEmpty { name.apply(to: target) }
            else if !name.isEmpty, Normalize.text(name.full) != Normalize.text(PersonName(target).full) { extra(tr("Other name"), name.full) }
            fill(\.nickname, o.nickname, tr("Other nickname"))
            fill(\.organizationName, o.organizationName, tr("Other company"))
            fill(\.departmentName, o.departmentName, tr("Other department"))
            fill(\.jobTitle, o.jobTitle, tr("Other job title"))
            fill(\.previousFamilyName, o.previousFamilyName, tr("Previous last name"))
            fill(\.phoneticGivenName, o.phoneticGivenName, tr("Other pronunciation"))
            fill(\.phoneticMiddleName, o.phoneticMiddleName, tr("Other pronunciation"))
            fill(\.phoneticFamilyName, o.phoneticFamilyName, tr("Other pronunciation"))
            func day(_ d: DateComponents) -> String { "\(d.year ?? 0)-\(d.month ?? 0)-\(d.day ?? 0)" }
            if let birthday = o.birthday {
                if let mine = target.birthday {
                    if day(mine) != day(birthday), !target.dates.contains(where: { day($0.value as DateComponents) == day(birthday) }) {
                        target.dates.append(CNLabeledValue(label: tr("Other birthday"), value: birthday as NSDateComponents))
                    }
                } else { target.birthday = birthday }
            }
            if target.nonGregorianBirthday == nil { target.nonGregorianBirthday = o.nonGregorianBirthday }
            if target.imageData == nil, let image = o.imageData { target.imageData = image }
            target.phoneNumbers += fresh(o.phoneNumbers, target.phoneNumbers) {
                let d = Normalize.digits($0.stringValue); return Normalize.phoneTail(d) ?? d
            }
            target.emailAddresses += fresh(o.emailAddresses, target.emailAddresses) { ($0 as String).lowercased() }
            target.urlAddresses += fresh(o.urlAddresses, target.urlAddresses) { ($0 as String).lowercased() }
            target.postalAddresses += fresh(o.postalAddresses, target.postalAddresses) {
                Normalize.text([$0.street, $0.city, $0.state, $0.postalCode, $0.country].joined(separator: " "))
            }
            target.contactRelations += fresh(o.contactRelations, target.contactRelations) { Normalize.text($0.name) }
            target.socialProfiles += fresh(o.socialProfiles, target.socialProfiles) { $0.service + $0.username + $0.urlString }
            target.instantMessageAddresses += fresh(o.instantMessageAddresses, target.instantMessageAddresses) { $0.service + $0.username }
            target.dates += fresh(o.dates, target.dates) { day($0 as DateComponents) }
        }
    }

    /// True when merging `others` into the saved card would add nothing, i.e. it already holds all of their information.
    static func holdsEverything(_ saved: CNContact, from others: [CNContact]) -> Bool {
        func size(_ c: CNContact) -> [Int] {
            [c.phoneNumbers.count, c.emailAddresses.count, c.urlAddresses.count, c.postalAddresses.count, c.contactRelations.count,
             c.socialProfiles.count, c.instantMessageAddresses.count, c.dates.count, c.birthday == nil ? 0 : 1,
             c.nonGregorianBirthday == nil ? 0 : 1, c.imageData == nil ? 0 : 1]
                + [c.givenName, c.middleName, c.familyName, c.nickname, c.organizationName, c.departmentName, c.jobTitle, c.previousFamilyName,
                   c.phoneticGivenName, c.phoneticMiddleName, c.phoneticFamilyName].map { $0.isEmpty ? 0 : 1 }
        }
        let trial = saved.mutableCopy() as! CNMutableContact
        merge(others, into: trial)
        return size(trial) == size(saved)
    }

    static func notes(_ all: [String]) -> String {
        var kept: [String] = []
        for n in all.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !n.isEmpty && !kept.contains(n) { kept.append(n) }
        return kept.joined(separator: "\n\n")
    }

    private static func fresh<T>(_ new: [CNLabeledValue<T>], _ old: [CNLabeledValue<T>],
                                 _ key: (T) -> String) -> [CNLabeledValue<T>] {
        var known = Set(old.map { key($0.value) })
        return new.filter { known.insert(key($0.value)).inserted }
            .map { CNLabeledValue(label: $0.label, value: $0.value) }
    }
}

enum CSV {
    static func make(_ people: [Person], _ data: Snapshot) -> String {
        let header = [tr("Name"), tr("Company"), tr("Job Title"), tr("Phone Numbers"), tr("Email"), tr("Groups"), tr("Account")]
        let rows = people.map { p in
            [p.name, p.organization, p.card.jobTitle,
             p.card.phoneNumbers.map(\.value.stringValue).joined(separator: " ; "),
             p.card.emailAddresses.map { $0.value as String }.joined(separator: " ; "),
             p.groupIDs.compactMap { data.group($0)?.name }.sorted().joined(separator: " ; "),
             data.account(p.accountID)?.name ?? ""]
        }
        // The byte order mark lets Excel and Numbers detect UTF-8 Arabic.
        return "\u{FEFF}" + ([header] + rows).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n")
    }
    static func escape(_ raw: String) -> String {
        // A leading = or @ would be run as a formula by spreadsheets.
        let v = raw.first.map { "=@".contains($0) } == true ? "'" + raw : raw
        return v.contains { ",\"\r\n".contains($0) || $0 == "\r\n" } ? "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : v
    }
}
