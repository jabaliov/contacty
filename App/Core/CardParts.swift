import Contacts
import Foundation

/// One field or list of a card: how to compare it, copy it, and tell when a save lost something from it.
struct CardPart: @unchecked Sendable {
    let same: (CNMutableContact, CNMutableContact) -> Bool
    /// Puts what the first card has here on the second one.
    let copy: (CNMutableContact, CNMutableContact) -> Void
    /// True when the second card holds less than the first one does.
    let lost: (CNMutableContact, CNMutableContact) -> Bool

    static let all: [CardPart] = [
        text(\.namePrefix), text(\.givenName), text(\.middleName), text(\.familyName), text(\.nameSuffix), text(\.nickname), text(\.previousFamilyName),
        text(\.phoneticGivenName), text(\.phoneticMiddleName), text(\.phoneticFamilyName), text(\.phoneticOrganizationName),
        text(\.organizationName), text(\.departmentName), text(\.jobTitle),
        CardPart(same: { $0.contactType == $1.contactType }, copy: { $1.contactType = $0.contactType }, lost: { _, _ in false }),
        CardPart(same: { day($0.birthday) == day($1.birthday) }, copy: { $1.birthday = $0.birthday }, lost: { $0.birthday != nil && $1.birthday == nil }),
        CardPart(same: { day($0.nonGregorianBirthday) == day($1.nonGregorianBirthday) }, copy: { $1.nonGregorianBirthday = $0.nonGregorianBirthday },
                 lost: { $0.nonGregorianBirthday != nil && $1.nonGregorianBirthday == nil }),
        CardPart(same: { $0.imageData == $1.imageData }, copy: { $1.imageData = $0.imageData }, lost: { $0.imageData != nil && $1.imageData == nil }),
        list(\.phoneNumbers) { $0.stringValue },
        list(\.emailAddresses) { $0 as String },
        list(\.urlAddresses) { $0 as String },
        list(\.postalAddresses) { [$0.street, $0.subLocality, $0.city, $0.subAdministrativeArea, $0.state, $0.postalCode, $0.country].joined(separator: "\n") },
        list(\.contactRelations) { $0.name },
        list(\.socialProfiles) { $0.username.isEmpty ? $0.urlString : $0.username },
        list(\.instantMessageAddresses) { $0.username },
        list(\.dates) { day($0 as DateComponents) },
    ]

    private static func day(_ d: DateComponents?) -> String {
        guard let d else { return "" }
        // The database answers with "undefined" where a card has no year.
        func part(_ n: Int?) -> String { n.flatMap { $0 == NSDateComponentUndefined ? nil : String($0) } ?? "" }
        return [part(d.year), part(d.month), part(d.day)].joined(separator: "-")
    }

    private static func text(_ path: ReferenceWritableKeyPath<CNMutableContact, String>) -> CardPart {
        CardPart(same: { $0[keyPath: path] == $1[keyPath: path] }, copy: { $1[keyPath: path] = $0[keyPath: path] },
                 lost: { $0[keyPath: path].contains { !$0.isWhitespace } && $1[keyPath: path].isEmpty })
    }

    private static func list<T>(_ path: ReferenceWritableKeyPath<CNMutableContact, [CNLabeledValue<T>]>, _ key: @escaping (T) -> String) -> CardPart {
        func rows(_ c: CNMutableContact) -> [String] { c[keyPath: path].map { ($0.label ?? "") + "\t" + key($0.value) } }
        func values(_ c: CNMutableContact) -> Set<String> {
            Set(c[keyPath: path].map { key($0.value).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        }
        return CardPart(same: { rows($0) == rows($1) }, copy: { from, to in
            let here = Dictionary(to[keyPath: path].map { ($0.identifier, $0) }, uniquingKeysWith: { a, _ in a })
            // An entry that is gone from the database comes back as a new one: its old identity belongs to nobody now.
            to[keyPath: path] = from[keyPath: path].map { v in
                here[v.identifier]?.settingLabel(v.label, value: v.value) ?? CNLabeledValue(label: v.label, value: v.value)
            }
        }, lost: { values($1).count < values($0).count })
    }

    static func open(_ c: CNContact) -> CNMutableContact { c.mutableCopy() as! CNMutableContact }

    /// The parts of `wanted` that did not reach `saved`.
    static func missing(_ wanted: CNContact, in saved: CNContact) -> [CardPart] {
        let a = open(wanted), b = open(saved)
        return all.filter { $0.lost(a, b) }
    }

    static func pack(_ c: CNContact) throws -> Data { try NSKeyedArchiver.archivedData(withRootObject: c.copy(), requiringSecureCoding: true) }
    static func unpack(_ d: Data) throws -> CNMutableContact {
        guard let c = try NSKeyedUnarchiver.unarchivedObject(ofClass: CNContact.self, from: d) else { throw Failure(tr("The saved copy of this card could not be read.")) }
        return open(c)
    }
}
