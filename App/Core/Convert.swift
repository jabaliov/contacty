import Contacts
import CryptoKit
import SwiftUI

/// The part of an email address after the @, which usually tells where its owner works.
enum Mail {
    static func domain(_ address: String) -> String? {
        guard let at = address.lastIndex(of: "@") else { return nil }
        let d = address[address.index(after: at)...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return d.contains(".") && !d.hasSuffix(".") ? d : nil
    }
    static func domains(_ c: CNContact) -> Set<String> { Set(c.emailAddresses.compactMap { domain($0.value as String) }) }
    /// "@example.edu", "example.edu" and "EXAMPLE.edu" are the same.
    static func clean(_ raw: String) -> String { raw.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased() }
    /// Anyone can have an address here, so it says nothing about where they work.
    static let open: Set = ["gmail.com", "googlemail.com", "hotmail.com", "outlook.com", "outlook.sa", "live.com", "msn.com", "yahoo.com", "ymail.com",
                            "icloud.com", "me.com", "mac.com", "aol.com", "proton.me", "protonmail.com", "gmx.com", "zoho.com", "windowslive.com"]
}

/// Changes how numbers begin, such as 05 to +966.
enum PhonePrefix {
    enum Change: Equatable { case none, wrong, to(String) }

    /// "+" and digits only, or nil for what is not a plain number (extensions, pauses, letters).
    static func compact(_ s: String) -> String? {
        var out = ""
        for c in s {
            if let n = c.wholeNumberValue, n < 10 { out += String(n) }
            else if c == "+", out.isEmpty { out = "+" }
            else if c.isWhitespace || "-().\u{2010}\u{2011}\u{2013}".contains(c) || c.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .format }) { continue }
            else { return nil }
        }
        return out
    }

    private static func code(_ digits: Substring) -> String? {
        [3, 2, 1].lazy.map { String(digits.prefix($0)) }.first { PhoneCode.regions[$0] != nil }
    }

    /// How a number begins, for the list to choose from. Short service numbers have no beginning worth changing.
    static func beginning(_ number: String) -> String? {
        guard let n = compact(number) else { return nil }
        let d = n.drop { $0 == "+" }
        guard d.count >= 7 else { return nil }
        for mark in ["+", "00"] where n.hasPrefix(mark) {
            let rest = n.dropFirst(mark.count), c = code(rest) ?? String(rest.prefix(3))
            // "+966 055…" keeps a zero it should not have.
            return mark + c + (rest.dropFirst(c.count).hasPrefix("0") ? "0" : "")
        }
        if n.hasPrefix("0") { return String(n.prefix(2)) }
        if n.count >= 11, let c = code(d) { return c }
        if n.count == 9, n.hasPrefix("5") { return "5" }
        return String(n.prefix(3))
    }

    static func change(_ number: String, from: [String], to: String) -> Change {
        guard let n = compact(number), let start = from.filter({ !$0.isEmpty && n.hasPrefix($0) }).max(by: { $0.count < $1.count }),
              n.drop(while: { $0 == "+" }).count >= 7 else { return .none }
        var rest = String(n.dropFirst(start.count)), kept = ""
        if to.hasPrefix("+"), PhoneCode.regions[String(to.dropFirst())] != nil {
            // A whole country code takes the place of the 0 or of another way to write that code. Digits of the
            // number itself stay: 05 to +966 gives +9665.
            let c = String(to.dropFirst()), international = start.hasPrefix("+") || start.hasPrefix("00")
            kept = start.hasPrefix("+") ? String(start.dropFirst()) : start.hasPrefix("00") ? String(start.dropFirst(2)) : start
            if kept.hasPrefix(c) { kept = String(kept.dropFirst(c.count)) } else if international { kept = "" }
            // Italy is the one that keeps the zero.
            if c != "39" {
                kept = String(kept.drop { $0 == "0" })
                if kept.isEmpty { rest = String(rest.drop { $0 == "0" }) }
            }
        }
        let new = to + kept + rest
        return new == n ? .none : isWhole(new) ? .to(new) : .wrong
    }

    /// Whether the result still has the length of a real number.
    private static func isWhole(_ n: String) -> Bool {
        if n.hasPrefix("+966") {
            let local = n.dropFirst(4)
            return local.hasPrefix("800") ? local.count == 10 : local.count == 9 && !local.hasPrefix("0")
        }
        if n.hasPrefix("05") { return n.count == 10 }
        return (n.hasPrefix("+") ? 8...15 : 7...15).contains(n.drop { $0 == "+" }.count)
    }

    struct Plan {
        var people: [Person] = [], numbers = 0, wrong: [String] = [], samples: [(before: String, after: String)] = []
    }
    static func plan(_ people: [Person], from: [String], to: String) -> Plan {
        var plan = Plan()
        guard !to.isEmpty, !from.isEmpty else { return plan }
        for p in people {
            var hit = false
            for v in p.card.phoneNumbers {
                let old = v.value.stringValue
                switch change(old, from: from, to: to) {
                case .none: break
                case .wrong: plan.wrong.append(old)
                case .to(let new):
                    hit = true; plan.numbers += 1
                    if plan.samples.count < 3 { plan.samples.append((old, new)) }
                }
            }
            if hit { plan.people.append(p) }
        }
        return plan
    }
    static func apply(_ c: CNMutableContact, from: [String], to: String) {
        c.phoneNumbers = c.phoneNumbers.map { v in
            if case .to(let new) = change(v.value.stringValue, from: from, to: to) { v.settingValue(CNPhoneNumber(stringValue: new)) } else { v }
        }
    }
}

extension Snapshot {
    private func count(_ keys: (Person) -> Set<String>, name: (String) -> String) -> [Company] {
        var cards: [String: Int] = [:]
        for p in people { for k in keys(p) { cards[k, default: 0] += 1 } }
        return cards.map { Company(id: $0.key, name: name($0.key), count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.id < $1.id }
    }
    var emailDomains: [Company] { count { Mail.domains($0.card) } name: { "@" + $0 } }
    var phoneBeginnings: [Company] { count { Set($0.card.phoneNumbers.compactMap { PhonePrefix.beginning($0.value.stringValue) }) } name: { $0 } }
    func people(domains: Set<String>) -> [Person] { people.filter { !Mail.domains($0.card).isDisjoint(with: domains) } }
    func people(_ field: ValueField, _ key: String) -> [Person] { people.filter { field.holds($0.card, key) } }
}

/// Giving one value of a field to many cards, sorted by what they hold now.
struct Assignment {
    let field: ValueField, value: String
    private(set) var empty: [Person] = [], other: [Person] = [], same: [Person] = []
    init(_ field: ValueField, _ value: String, _ people: [Person]) {
        (self.field, self.value) = (field, value)
        for p in people {
            let now = field.values(p.card).first ?? ""
            if now.isEmpty { empty.append(p) } else if field.key(now) == field.key(value) { same.append(p) } else { other.append(p) }
        }
    }
    /// A different spelling of the same value is always brought into line.
    func targets(keepOthers: Bool) -> [Person] {
        empty + same.filter { field.values($0.card).first != value } + (keepOthers ? [] : other)
    }
    /// The values that would be replaced, most common first.
    var replaced: [(name: String, count: Int)] {
        Dictionary(grouping: other) { field.values($0.card).first ?? "" }.map { ($0.key, $0.value.count) }.sorted { ($1.1, $0.0) < ($0.1, $1.0) }
    }
}

/// A poster that tells who is calling: what the card knows and the call screen does not show.
struct CallerInfo: Equatable {
    struct Line: Equatable { let icon: String, text: String }
    var job = "", company = "", department = ""
    var details: [Line] = []
    var isEmpty: Bool { job.isEmpty && company.isEmpty && department.isEmpty && details.isEmpty }
    /// To notice that the card has changed since the poster was made.
    var text: String { ([job, company, department] + details.map(\.text)).joined(separator: "\n") }
    /// The same in every interface language, so switching it does not redraw every poster.
    private(set) var mark = ""

    init(_ p: Person, groups: [String], note: String = "") {
        let c = p.card
        func clean(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        job = clean(c.jobTitle); department = clean(c.departmentName)
        // A card known only by its company already shows it as the name.
        company = p.organization == p.name ? "" : clean(p.organization)
        func add(_ icon: String, _ s: String) { if !s.isEmpty { details.append(Line(icon: icon, text: s)) } }
        add("note.text", String(clean(note).prefix(160)))
        if p.name != c.nickname { add("quote.bubble", clean(c.nickname)) }
        add("folder", groups.joined(separator: tr(", ")))
        add("person.2", c.contactRelations.prefix(2).map { r in
            let label = r.label.map { CNLabeledValue<NSString>.localizedString(forLabel: $0) } ?? ""
            return label.isEmpty ? r.value.name : "\(label): \(r.value.name)"
        }.joined(separator: tr(", ")))
        if let a = c.postalAddresses.first?.value { add("mappin.and.ellipse", [a.city, a.country].map(clean).filter { !$0.isEmpty }.joined(separator: tr(", "))) }
        if let b = c.birthday, let m = b.month, let d = b.day, let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2024, month: m, day: d)) {
            add("gift", date.formatted(.dateTime.day().month(.wide).locale(.app)))
        }
        if let e = c.emailAddresses.first { add("envelope", e.value as String) }
        let place = c.postalAddresses.first.map { [$0.value.city, $0.value.country] } ?? []
        mark = ([job, company, department, c.nickname] + groups + c.contactRelations.prefix(2).flatMap { [$0.label ?? "", $0.value.name] } + place
                + ["\(c.birthday?.month ?? 0)-\(c.birthday?.day ?? 0)", c.emailAddresses.first.map { $0.value as String } ?? ""]).joined(separator: "\n")
    }
}

struct CallerPoster: View {
    let info: CallerInfo
    /// The poster this card had before, kept behind the text.
    let background: CGImage?
    let photo: CGImage?
    static let size = CGSize(width: 428, height: 926)

    /// The same company always has the same colour, so it is known before it is read.
    private var tint: Color {
        let key = Normalize.text(info.company.isEmpty ? info.text : info.company)
        let hues = [0.60, 0.75, 0.45, 0.02, 0.88, 0.53, 0.08, 0.67]
        return Color(hue: hues[key.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFFFF } % hues.count], saturation: 0.65, brightness: 0.42)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let background {
                Image(decorative: background, scale: 1).resizable().scaledToFill().frame(width: Self.size.width, height: Self.size.height).clipped()
                LinearGradient(stops: [.init(color: .clear, location: 0.3), .init(color: .black.opacity(0.72), location: 0.5), .init(color: .black.opacity(0.72), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [tint, tint.mix(with: .black, by: 0.55)], startPoint: .top, endPoint: .bottom)
            }
            // Measured during a call: a two-line name ends at 208 and the buttons start at 641.
            ViewThatFits(in: .vertical) { ForEach([1.2, 1.1, 1, 0.9, 0.8, 0.7, 0.6], id: \.self) { content($0) } }
                .frame(width: 364, height: background == nil ? 345 : 225, alignment: background == nil ? .top : .bottom)
                .clipped()
                .padding(.top, background == nil ? 270 : 390)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white).appLanguage().environment(\.colorScheme, .dark)
    }

    private func content(_ s: Double) -> some View {
        VStack(spacing: 14 * s) {
            if background == nil, let photo {
                Image(decorative: photo, scale: 1).resizable().scaledToFill().frame(width: 104 * s, height: 104 * s).clipShape(.circle)
            }
            if !info.job.isEmpty { Text(info.job).font(.system(size: 32 * s, weight: .bold)).lineLimit(2) }
            if !info.company.isEmpty { Text(info.company).font(.system(size: 28 * s, weight: .semibold)).lineLimit(2) }
            if !info.department.isEmpty { Text(info.department).font(.system(size: 22 * s, weight: .medium)).lineLimit(2) }
            VStack(spacing: 9 * s) {
                ForEach(Array(info.details.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .firstTextBaseline, spacing: 8 * s) {
                        Image(systemName: line.icon).font(.system(size: 17 * s))
                        Text(line.text).font(.system(size: 20 * s)).lineLimit(line.icon == "note.text" ? 4 : 2)
                    }
                }
            }.padding(.top, 4 * s)
        }
        .multilineTextAlignment(.center).minimumScaleFactor(0.7).frame(width: 364).fixedSize(horizontal: false, vertical: true)
    }

    @MainActor static func draw(_ info: CallerInfo, background: CGImage?, photo: CGImage?) throws -> CGImage {
        let renderer = ImageRenderer(content: CallerPoster(info: info, background: background, photo: photo))
        renderer.scale = 3; renderer.isOpaque = true
        guard let image = renderer.cgImage else { throw Failure(tr("Could not draw the poster.")) }
        return image
    }
}

/// What is known about a poster made from a card's information, found again by the poster's own content.
struct CallerRecord: Codable, Sendable {
    let contactID: String, text: String, note: Bool, made: Date
    var mark: String?
    var background = false
    static func key(_ poster: Poster) -> String { SHA256.hash(data: poster.data).map { String(format: "%02x", $0) }.joined() }
}
