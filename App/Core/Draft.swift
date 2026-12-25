import Contacts
import Foundation

struct Field: Identifiable, Equatable {
    let id = UUID()
    var label: String
    var value: String
}

struct AddressField: Identifiable, Equatable {
    let id = UUID()
    var label: String
    var street = "", city = "", state = "", postalCode = "", country = ""
    var isEmpty: Bool { [street, city, state, postalCode, country].allSatisfy { $0.isEmpty } }
}

/// A dated event other than the birthday, such as an anniversary.
struct DateField: Identifiable, Equatable {
    let id = UUID()
    var label: String
    var date = Date.now
    var hasYear = true
}

/// An account on a service: a social profile or a messaging address.
struct AccountField: Identifiable, Equatable {
    let id = UUID()
    var service: String
    var user: String
}

/// Editable copy of a card. `apply` writes back only what the person actually changed.
struct Draft {
    var isCompany = false
    var prefix = "", given = "", middle = "", family = "", suffix = "", nickname = ""
    var previousFamily = "", phoneticGiven = "", phoneticMiddle = "", phoneticFamily = "", phoneticOrganization = ""
    var organization = "", department = "", job = ""
    var phones: [Field] = [], emails: [Field] = [], urls: [Field] = []
    /// Relatives and other people, by relation.
    var relations: [Field] = []
    var dates: [DateField] = []
    var social: [AccountField] = [], messaging: [AccountField] = []
    var hasHijri = false
    var hijri = Date.now
    /// Nil until it has been read through the Contacts app.
    var note: String?
    /// Why the note could not be read. Not part of the card.
    var noteProblem: String?
    var addresses: [AddressField] = []
    var hasBirthday = false
    var birthdayHasYear = true
    var birthday = Date.now
    var image: Data?
    var groups: Set<String> = []
    var accountID = ""

    private var originalPhones: [UUID: CNLabeledValue<CNPhoneNumber>] = [:]
    private var originalStrings: [UUID: CNLabeledValue<NSString>] = [:]
    private var originalAddresses: [UUID: CNLabeledValue<CNPostalAddress>] = [:]
    private var originalBirthday: (Bool, Bool, Date) = (false, true, .now)
    private var originalImage: Data?
    private var originalRelations: [UUID: CNLabeledValue<CNContactRelation>] = [:]
    private var originalDates: [UUID: CNLabeledValue<NSDateComponents>] = [:]
    private var originalDateFields: [UUID: DateField] = [:]
    private var originalSocial: [UUID: CNLabeledValue<CNSocialProfile>] = [:]
    private var originalMessaging: [UUID: CNLabeledValue<CNInstantMessageAddress>] = [:]
    private var originalHijri: (Bool, Date) = (false, .now)
    private(set) var originalNote: String?

    static let hijriCalendar = Calendar(identifier: .islamicUmmAlQura)

    init(accountID: String, groups: Set<String> = [], organization: String = "") {
        self.accountID = accountID
        self.groups = groups
        self.organization = organization
        phones = [Field(label: CNLabelPhoneNumberMobile, value: "")]
        setLoadedNote("")
        originalBirthday = (hasBirthday, birthdayHasYear, birthday)
    }

    init(card c: CNContact, person: Person) {
        isCompany = c.contactType == .organization
        prefix = c.namePrefix; given = c.givenName; middle = c.middleName; family = c.familyName; suffix = c.nameSuffix
        nickname = c.nickname; organization = c.organizationName; department = c.departmentName; job = c.jobTitle
        previousFamily = c.previousFamilyName; phoneticGiven = c.phoneticGivenName; phoneticMiddle = c.phoneticMiddleName
        phoneticFamily = c.phoneticFamilyName
        phoneticOrganization = c.isKeyAvailable(CNContactPhoneticOrganizationNameKey) ? c.phoneticOrganizationName : ""
        for v in c.contactRelations {
            let f = Field(label: v.label ?? CNLabelOther, value: v.value.name)
            relations.append(f); originalRelations[f.id] = v
        }
        for v in c.dates {
            let d = v.value as DateComponents
            let hasYear = d.year != nil && d.year != NSDateComponentUndefined
            let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: hasYear ? d.year : 2000, month: d.month, day: d.day)) ?? .now
            let f = DateField(label: v.label ?? CNLabelOther, date: date, hasYear: hasYear)
            dates.append(f); originalDates[f.id] = v; originalDateFields[f.id] = f
        }
        for v in c.socialProfiles {
            let f = AccountField(service: v.value.service, user: v.value.username.isEmpty ? v.value.urlString : v.value.username)
            social.append(f); originalSocial[f.id] = v
        }
        for v in c.instantMessageAddresses {
            let f = AccountField(service: v.value.service, user: v.value.username)
            messaging.append(f); originalMessaging[f.id] = v
        }
        if let h = c.nonGregorianBirthday, let date = (h.calendar ?? Self.hijriCalendar).date(from: h) {
            hasHijri = true; hijri = date
        }
        originalHijri = (hasHijri, hijri)
        for v in c.phoneNumbers {
            let f = Field(label: v.label ?? CNLabelOther, value: v.value.stringValue)
            phones.append(f); originalPhones[f.id] = v
        }
        for v in c.emailAddresses {
            let f = Field(label: v.label ?? CNLabelOther, value: v.value as String)
            emails.append(f); originalStrings[f.id] = v
        }
        for v in c.urlAddresses {
            let f = Field(label: v.label ?? CNLabelOther, value: v.value as String)
            urls.append(f); originalStrings[f.id] = v
        }
        for v in c.postalAddresses {
            let a = v.value
            let f = AddressField(label: v.label ?? CNLabelOther, street: a.street, city: a.city, state: a.state,
                                 postalCode: a.postalCode, country: a.country)
            addresses.append(f); originalAddresses[f.id] = v
        }
        if let b = c.birthday {
            hasBirthday = true
            birthdayHasYear = b.year != nil
            birthday = Calendar(identifier: .gregorian).date(from: DateComponents(year: b.year ?? 2000, month: b.month, day: b.day)) ?? .now
        }
        originalBirthday = (hasBirthday, birthdayHasYear, birthday)
        image = c.imageData ?? c.thumbnailImageData
        originalImage = image
        groups = person.groupIDs
        accountID = person.accountID
    }

    /// True when the visible fields are the same.
    func same(as o: Draft) -> Bool {
        isCompany == o.isCompany
            && [prefix, given, middle, family, suffix, nickname, organization, department, job, accountID]
            == [o.prefix, o.given, o.middle, o.family, o.suffix, o.nickname, o.organization, o.department, o.job, o.accountID]
            && phones == o.phones && emails == o.emails && urls == o.urls && addresses == o.addresses
            && (hasBirthday, birthdayHasYear, birthday) == (o.hasBirthday, o.birthdayHasYear, o.birthday)
            && image == o.image && groups == o.groups
            && [previousFamily, phoneticGiven, phoneticMiddle, phoneticFamily, phoneticOrganization]
            == [o.previousFamily, o.phoneticGiven, o.phoneticMiddle, o.phoneticFamily, o.phoneticOrganization]
            && relations == o.relations && dates == o.dates && social == o.social && messaging == o.messaging
            && (hasHijri, hijri) == (o.hasHijri, o.hijri) && note == o.note
    }

    @MainActor mutating func readNote(_ id: String, _ backend: any Backend) {
        do { setLoadedNote(try backend.note(id)) }
        catch { noteProblem = tr("Could not read the note: \(error.localizedDescription)") }
    }

    /// The note arrives later, so it becomes part of the starting point once read.
    mutating func setLoadedNote(_ text: String) { note = text; originalNote = text }
    var noteChanged: Bool { note != nil && note != originalNote }

    var isEmpty: Bool {
        [prefix, given, middle, family, suffix, nickname, organization, department, job].allSatisfy { clean($0).isEmpty }
            && (phones + emails + urls + relations).allSatisfy { clean($0.value).isEmpty } && addresses.allSatisfy(\.isEmpty)
            && (social + messaging).allSatisfy { clean($0.user).isEmpty } && dates.isEmpty && !hasHijri && clean(note ?? "").isEmpty
    }

    private func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    func apply(to c: CNMutableContact) {
        c.contactType = isCompany ? .organization : .person
        c.namePrefix = clean(prefix); c.givenName = clean(given); c.middleName = clean(middle)
        c.familyName = clean(family); c.nameSuffix = clean(suffix); c.nickname = clean(nickname)
        c.organizationName = clean(organization); c.departmentName = clean(department); c.jobTitle = clean(job)
        c.phoneNumbers = phones.compactMap { f in
            let v = clean(f.value)
            guard !v.isEmpty else { return nil }
            guard let old = originalPhones[f.id] else { return CNLabeledValue(label: f.label, value: CNPhoneNumber(stringValue: v)) }
            let value = old.value.stringValue == v ? old.value : CNPhoneNumber(stringValue: v)
            return old.settingLabel(f.label, value: value)
        }
        c.emailAddresses = strings(emails)
        c.urlAddresses = strings(urls)
        c.postalAddresses = addresses.compactMap { f in
            guard !f.isEmpty else { return nil }
            let old = originalAddresses[f.id]
            let a = (old?.value.mutableCopy() as? CNMutablePostalAddress) ?? CNMutablePostalAddress()
            a.street = f.street; a.city = f.city; a.state = f.state; a.postalCode = f.postalCode; a.country = f.country
            return old?.settingLabel(f.label, value: a) ?? CNLabeledValue(label: f.label, value: a)
        }
        if (hasBirthday, birthdayHasYear, birthday) != originalBirthday {
            if hasBirthday {
                let cal = Calendar(identifier: .gregorian)
                var parts = cal.dateComponents(birthdayHasYear ? [.year, .month, .day] : [.month, .day], from: birthday)
                parts.calendar = cal
                c.birthday = parts
            } else {
                c.birthday = nil
            }
        }
        if image != originalImage { c.imageData = image }

        c.previousFamilyName = clean(previousFamily); c.phoneticGivenName = clean(phoneticGiven)
        c.phoneticMiddleName = clean(phoneticMiddle); c.phoneticFamilyName = clean(phoneticFamily)
        if c.isKeyAvailable(CNContactPhoneticOrganizationNameKey) || !clean(phoneticOrganization).isEmpty {
            c.phoneticOrganizationName = clean(phoneticOrganization)
        }
        c.contactRelations = relations.compactMap { f in
            let v = clean(f.value)
            guard !v.isEmpty else { return nil }
            let value = originalRelations[f.id]?.value.name == v ? originalRelations[f.id]!.value : CNContactRelation(name: v)
            return originalRelations[f.id]?.settingLabel(f.label, value: value) ?? CNLabeledValue(label: f.label, value: value)
        }
        let gregorian = Calendar(identifier: .gregorian)
        c.dates = dates.map { f in
            if let old = originalDates[f.id], originalDateFields[f.id] == f { return old }
            var parts = gregorian.dateComponents(f.hasYear ? [.year, .month, .day] : [.month, .day], from: f.date)
            parts.calendar = gregorian
            let value = parts as NSDateComponents
            return originalDates[f.id]?.settingLabel(f.label, value: value) ?? CNLabeledValue(label: f.label, value: value)
        }
        c.socialProfiles = social.compactMap { f in
            let user = clean(f.user)
            guard !user.isEmpty else { return nil }
            if let old = originalSocial[f.id], old.value.service == f.service,
               user == (old.value.username.isEmpty ? old.value.urlString : old.value.username) { return old }
            let isLink = user.hasPrefix("http")
            let value = CNSocialProfile(urlString: isLink ? user : nil, username: isLink ? nil : user, userIdentifier: nil, service: f.service)
            return CNLabeledValue(label: nil, value: value)
        }
        c.instantMessageAddresses = messaging.compactMap { f in
            let user = clean(f.user)
            guard !user.isEmpty else { return nil }
            if let old = originalMessaging[f.id], old.value.service == f.service, old.value.username == user { return old }
            return CNLabeledValue(label: nil, value: CNInstantMessageAddress(username: user, service: f.service))
        }
        if (hasHijri, hijri) != originalHijri {
            if hasHijri {
                var parts = Self.hijriCalendar.dateComponents([.year, .month, .day], from: hijri)
                parts.calendar = Self.hijriCalendar
                c.nonGregorianBirthday = parts
            } else {
                c.nonGregorianBirthday = nil
            }
        }
    }


    private func strings(_ fields: [Field]) -> [CNLabeledValue<NSString>] {
        fields.compactMap { f in
            let v = clean(f.value)
            guard !v.isEmpty else { return nil }
            return originalStrings[f.id]?.settingLabel(f.label, value: v as NSString) ?? CNLabeledValue(label: f.label, value: v as NSString)
        }
    }
}
