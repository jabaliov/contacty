import Contacts
import Foundation

/// Every list on a card, edited the same way through the tools: add_, remove_, replace_, relabel_ and set_ for each kind.
/// ContactyTool/Catalog.swift describes the same names to AI assistants.
enum CardList: String, CaseIterable {
    case phones, emails, urls, addresses, related, social, messaging, dates

    static let verbs = ["add", "remove", "replace", "relabel", "set"]
    static func keys(_ verbs: [String] = verbs) -> [String] { allCases.flatMap { k in verbs.map { "\($0)_\(k.rawValue)" } } }

    // MARK: Labels

    static let labels: [String: String] = [
        "mobile": CNLabelPhoneNumberMobile, "iphone": CNLabelPhoneNumberiPhone, "main": CNLabelPhoneNumberMain,
        "home_fax": CNLabelPhoneNumberHomeFax, "work_fax": CNLabelPhoneNumberWorkFax, "pager": CNLabelPhoneNumberPager,
        "home": CNLabelHome, "work": CNLabelWork, "other": CNLabelOther, "school": CNLabelSchool,
        "homepage": CNLabelURLAddressHomePage, "anniversary": CNLabelDateAnniversary,
        "father": CNLabelContactRelationFather, "mother": CNLabelContactRelationMother, "parent": CNLabelContactRelationParent,
        "brother": CNLabelContactRelationBrother, "sister": CNLabelContactRelationSister, "child": CNLabelContactRelationChild,
        "son": CNLabelContactRelationSon, "daughter": CNLabelContactRelationDaughter, "friend": CNLabelContactRelationFriend,
        "spouse": CNLabelContactRelationSpouse, "husband": CNLabelContactRelationHusband, "wife": CNLabelContactRelationWife,
        "partner": CNLabelContactRelationPartner, "assistant": CNLabelContactRelationAssistant, "manager": CNLabelContactRelationManager,
    ]
    static func labelName(_ label: String?) -> String {
        guard let label, !label.isEmpty else { return "" }
        return labels.first { $0.value == label }?.key ?? CNLabeledValue<NSString>.localizedString(forLabel: label)
    }
    static func label(_ name: String?, _ standard: String?) -> String? {
        guard let name, !name.isEmpty else { return standard }
        return labels[name.lowercased()] ?? name
    }

    var standardLabel: String? {
        switch self {
        case .phones: CNLabelPhoneNumberMobile
        case .emails, .addresses: CNLabelHome
        case .urls: CNLabelURLAddressHomePage
        case .related, .social, .messaging: nil
        case .dates: CNLabelOther
        }
    }
    var title: String {
        switch self {
        case .phones: tr("Phone Number")
        case .emails: tr("Email")
        case .urls: tr("Link")
        case .addresses: tr("Address")
        case .related: tr("Related Name")
        case .social: tr("Account")
        case .messaging: tr("Messaging Account")
        case .dates: tr("Date")
        }
    }

    // MARK: Dates

    /// "YYYY-MM-DD", or "MM-DD" without a year, in the given calendar.
    static func date(_ s: String, _ id: Calendar.Identifier = .gregorian) throws -> DateComponents? {
        if s.isEmpty { return nil }
        let parts = s.split(separator: "-").map { Int($0) }
        let cal = Calendar(identifier: id)
        guard parts.allSatisfy({ $0 != nil }), parts.count == 2 || parts.count == 3 else { throw Failure(tr("Write the date “\(s)” as YYYY-MM-DD or MM-DD.")) }
        let n = parts.compactMap { $0 }
        var d = DateComponents(year: n.count == 3 ? n[0] : nil, month: n[n.count - 2], day: n[n.count - 1])
        let trial = DateComponents(calendar: cal, year: d.year ?? (id == .gregorian ? 2000 : 1445), month: d.month, day: d.day)
        guard trial.isValidDate else { throw Failure(tr("The date “\(s)” is not valid.")) }
        d.calendar = cal
        return d
    }
    static func text(_ d: DateComponents?) -> String? {
        guard let d, let m = d.month, let day = d.day else { return nil }
        return (d.year.map { String(format: "%04d-", $0) } ?? "") + String(format: "%02d-%02d", m, day)
    }

    // MARK: Services

    static let socialServices: [String: String] = [
        "twitter": CNSocialProfileServiceTwitter, "x": CNSocialProfileServiceTwitter, "facebook": CNSocialProfileServiceFacebook,
        "linkedin": CNSocialProfileServiceLinkedIn, "flickr": CNSocialProfileServiceFlickr, "myspace": CNSocialProfileServiceMySpace,
        "sinaweibo": CNSocialProfileServiceSinaWeibo, "tencentweibo": CNSocialProfileServiceTencentWeibo, "yelp": CNSocialProfileServiceYelp,
        "gamecenter": CNSocialProfileServiceGameCenter,
    ]
    static let messagingServices: [String: String] = [
        "aim": CNInstantMessageServiceAIM, "facebook": CNInstantMessageServiceFacebook, "gadugadu": CNInstantMessageServiceGaduGadu,
        "googletalk": CNInstantMessageServiceGoogleTalk, "icq": CNInstantMessageServiceICQ, "jabber": CNInstantMessageServiceJabber,
        "msn": CNInstantMessageServiceMSN, "qq": CNInstantMessageServiceQQ, "skype": CNInstantMessageServiceSkype, "yahoo": CNInstantMessageServiceYahoo,
    ]
    static func service(_ name: String, _ known: [String: String]) -> String {
        known[name.lowercased().replacingOccurrences(of: " ", with: "")] ?? name
    }

    // MARK: Reading

    /// What get_contacts shows for one list.
    func read(_ c: CNContact) -> [[String: String]] {
        func rows<T>(_ list: [CNLabeledValue<T>], _ fields: (T) -> [String: String]) -> [[String: String]] {
            list.map { item in
                var d = fields(item.value).filter { !$0.value.isEmpty }
                let name = Self.labelName(item.label)
                if !name.isEmpty { d["label"] = name }
                return d
            }
        }
        switch self {
        case .phones: return rows(c.phoneNumbers) { ["value": $0.stringValue] }
        case .emails: return rows(c.emailAddresses) { ["value": $0 as String] }
        case .urls: return rows(c.urlAddresses) { ["value": $0 as String] }
        case .addresses: return rows(c.postalAddresses) { p in
            ["value": Self.addressText(p), "street": p.street, "city": p.city, "state": p.state, "postal_code": p.postalCode, "country": p.country]
        }
        case .related: return rows(c.contactRelations) { ["value": $0.name] }
        case .social: return rows(c.socialProfiles) { ["service": $0.service, "username": $0.username, "url": $0.urlString] }
        case .messaging: return rows(c.instantMessageAddresses) { ["service": $0.service, "username": $0.username] }
        case .dates: return rows(c.dates) { ["value": Self.text($0 as DateComponents) ?? ""] }
        }
    }
    static func addressText(_ p: CNPostalAddress) -> String {
        [p.street, p.city, p.state, p.postalCode, p.country].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    // MARK: Changing

    /// Applies this kind's verbs found in `a`. Order: set, replace, relabel, remove, add.
    /// Returns whether anything was asked; every miss throws, so a wrong value changes nothing.
    func edit(_ c: CNMutableContact, _ a: Args, who: String) throws -> Bool {
        switch self {
        case .phones:
            return try apply(c, \.phoneNumbers, a, who: who, keys: { [Doctor.canonical($0.stringValue)] }, match: Doctor.canonical) { raw, _ in
                let (value, label) = try Self.entry(raw, title)
                guard !Normalize.digits(value).isEmpty else { throw Failure(tr("“\(value)” is not a phone number.")) }
                return (CNPhoneNumber(stringValue: value), label)
            }
        case .emails:
            return try apply(c, \.emailAddresses, a, who: who, keys: { [($0 as String).lowercased()] }, match: { $0.lowercased() }) { raw, _ in
                let (value, label) = try Self.entry(raw, title)
                return (value as NSString, label)
            }
        case .urls:
            return try apply(c, \.urlAddresses, a, who: who, keys: { [Self.bare($0 as String)] }, match: Self.bare) { raw, _ in
                let (value, label) = try Self.entry(raw, title)
                return (value as NSString, label)
            }
        case .related:
            return try apply(c, \.contactRelations, a, who: who, keys: { [$0.name] }, match: { $0 }) { raw, _ in
                let (value, label) = try Self.entry(raw, title)
                return (CNContactRelation(name: value), label)
            }
        case .dates:
            return try apply(c, \.dates, a, who: who, keys: { [Self.text($0 as DateComponents) ?? ""] }, match: { (try? Self.date($0)).flatMap(Self.text) ?? $0 }) { raw, _ in
                let (value, label) = try Self.entry(raw, title)
                guard let d = try Self.date(value) else { throw Failure(tr("A date is required.")) }
                return (d as NSDateComponents, label)
            }
        case .addresses:
            return try apply(c, \.postalAddresses, a, who: who,
                             keys: { [Self.addressText($0).lowercased(), $0.street.lowercased()].filter { !$0.isEmpty } }, match: { $0.lowercased() }) { raw, old in
                guard let o = raw as? [String: Any] else { throw Failure(tr("Write an address as an item with street, city, state, postal_code, country and label.")) }
                let e = Args(o); try e.only("street", "city", "state", "postal_code", "country", "label")
                let p = (old?.mutableCopy() as? CNMutablePostalAddress) ?? CNMutablePostalAddress()
                for (key, path) in [("street", \CNMutablePostalAddress.street), ("city", \.city), ("state", \.state),
                                    ("postal_code", \.postalCode), ("country", \.country)] {
                    if let v = try e.text(key) { p[keyPath: path] = v }
                }
                guard !Self.addressText(p).isEmpty else { throw Failure(tr("The address is empty.")) }
                return (p, try e.text("label"))
            }
        case .social:
            return try apply(c, \.socialProfiles, a, who: who,
                             keys: { [$0.username.lowercased(), Self.bare($0.urlString)].filter { !$0.isEmpty } }, match: { Self.bare($0.lowercased()) }) { raw, _ in
                var o: [String: Any] = (raw as? [String: Any]) ?? [:]
                if let s = raw as? String { o = s.contains("/") ? ["url": s] : ["username": s] }
                let e = Args(o); try e.only("service", "username", "url", "label")
                let user = try e.text("username") ?? "", url = try e.text("url") ?? ""
                guard !user.isEmpty || !url.isEmpty else { throw Failure(tr("A profile needs username or url.")) }
                let service = try e.text("service").map { Self.service($0, Self.socialServices) }
                return (CNSocialProfile(urlString: url.isEmpty ? nil : url, username: user.isEmpty ? nil : user, userIdentifier: nil, service: service), try e.text("label"))
            }
        case .messaging:
            return try apply(c, \.instantMessageAddresses, a, who: who, keys: { [$0.username.lowercased()] }, match: { $0.lowercased() }) { raw, _ in
                var o: [String: Any] = (raw as? [String: Any]) ?? [:]
                if let s = raw as? String { o = ["username": s] }
                let e = Args(o); try e.only("service", "username", "label")
                let user = try e.need("username")
                let service = try e.text("service").map { Self.service($0, Self.messagingServices) } ?? ""
                return (CNInstantMessageAddress(username: user, service: service), try e.text("label"))
            }
        }
    }

    /// Accepts "value" as well as {"value": "…", "label": "…"}.
    static func entry(_ raw: Any, _ title: String) throws -> (String, String?) {
        if let s = raw as? String {
            let v = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty else { throw Failure(tr("\(title) is empty.")) }
            return (v, nil)
        }
        guard let o = raw as? [String: Any] else { throw Failure(tr("\(title): every item is text, or value with label.")) }
        let e = Args(o); try e.only("value", "label")
        return (try e.need("value"), try e.text("label"))
    }
    /// Links match whether or not they carry https:// or a trailing slash.
    static func bare(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://"] where t.hasPrefix(p) { t.removeFirst(p.count) }
        if t.hasPrefix("www.") { t.removeFirst(4) }
        while t.hasSuffix("/") { t.removeLast() }
        return t
    }

    private func list(_ a: Args, _ verb: String) -> [Any]? {
        guard let v = a.values["\(verb)_\(rawValue)"] else { return nil }
        return (v as? [Any]) ?? [v]
    }

    private func apply<T>(_ c: CNMutableContact, _ path: ReferenceWritableKeyPath<CNMutableContact, [CNLabeledValue<T>]>, _ a: Args, who: String,
                          keys: (T) -> [String], match: (String) -> String,
                          make: (Any, T?) throws -> (T, String?)) throws -> Bool {
        var touched = false
        let standard = standardLabel
        func find(_ raw: Any) throws -> (Int, String) {
            guard let s = raw as? String, !s.isEmpty else { throw Failure(tr("\(title) to look for must be text.")) }
            let m = match(s)
            guard let i = c[keyPath: path].firstIndex(where: { keys($0.value).contains(m) }) else { throw Failure(tr("\(title) “\(s)” is not on the card “\(who)”.")) }
            return (i, s)
        }
        if let items = list(a, "set") {
            c[keyPath: path] = try items.map { raw in
                let (value, label) = try make(raw, nil)
                return CNLabeledValue(label: Self.label(label, standard), value: value)
            }
            touched = true
        }
        for raw in list(a, "replace") ?? [] {
            guard let o = raw as? [String: Any] else { throw Failure(tr("replace_\(rawValue): every item needs from and to.")) }
            let r = Args(o); try r.only("from", "to")
            guard let to = r.values["to"] else { throw Failure(tr("“to” is required.")) }
            let (i, _) = try find(r.values["from"] ?? "")
            let old = c[keyPath: path][i]
            let (value, label) = try make(to, old.value)
            var list = c[keyPath: path]
            list[i] = CNLabeledValue(label: Self.label(label, old.label), value: value)
            c[keyPath: path] = list
            touched = true
        }
        for raw in list(a, "relabel") ?? [] {
            guard let o = raw as? [String: Any] else { throw Failure(tr("relabel_\(rawValue): every item needs value and label.")) }
            let r = Args(o); try r.only("value", "label")
            let (i, _) = try find(r.values["value"] ?? "")
            var list = c[keyPath: path]
            list[i] = list[i].settingLabel(Self.label(try r.text("label"), nil))
            c[keyPath: path] = list
            touched = true
        }
        for raw in list(a, "remove") ?? [] {
            _ = try find(raw)
            let m = match(raw as? String ?? "")
            c[keyPath: path] = c[keyPath: path].filter { !keys($0.value).contains(m) }
            touched = true
        }
        for raw in list(a, "add") ?? [] {
            let (value, label) = try make(raw, nil)
            let new = keys(value)
            if c[keyPath: path].contains(where: { !Set(keys($0.value)).isDisjoint(with: new) }) { continue }
            c[keyPath: path].append(CNLabeledValue(label: Self.label(label, standard), value: value))
            touched = true
        }
        return touched
    }
}
