import Contacts
import SwiftUI

struct Detail: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    var body: some View {
        let chosen = book.data.people.filter { screen.selection.contains($0.id) }
        Group {
            if screen.scope == .issues {
                if let issue = book.issues.first(where: { $0.id == screen.issueID }) {
                    IssueDetail(issue: issue).id(issue.id)
                } else {
                    ContentUnavailableView("Choose an issue to see how to solve it", systemImage: "stethoscope")
                }
            } else if chosen.count == 1 {
                Group {
                    if screen.editing { InlineEditor(person: chosen[0]) } else { CardView(person: chosen[0]) }
                }
                .id(chosen[0].id + (screen.editing ? "/edit" : ""))
                .toolbar {
                    ToolbarItem {
                        Menu { PeopleActions(people: chosen) } label: { Label("More", systemImage: "ellipsis") }
                            .menuIndicator(.hidden).help("More")
                    }
                }
            } else if chosen.count > 1 {
                ManyView(people: chosen)
            } else {
                ContentUnavailableView("Choose a Contact", systemImage: "person.crop.circle",
                                       description: Text("To edit several cards together, select them while holding ⌘."))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            ToolbarItem { UndoButton() }
            if screen.scope != .issues {
                ToolbarSpacer(.fixed)
                ToolbarItem { EditSwitch() }
            }
        }
    }
}

struct EditSwitch: View {
    @Environment(Screen.self) private var screen
    var body: some View {
        @Bindable var screen = screen
        Toggle(isOn: $screen.editing) {
            Label(screen.editing ? tr("Edit Mode is on") : tr("Edit Mode"), systemImage: screen.editing ? "pencil.circle.fill" : "pencil")
        }
        .toggleStyle(.button).keyboardShortcut("e")
        .help(screen.editing ? tr("Turn off Edit Mode and go back to viewing (⌘E)") : tr("Edit any card as soon as you choose it (⌘E)"))
    }
}

struct CardView: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.openURL) private var openURL
    let person: Person
    private var card: CNContact { person.card }
    @State private var note: String?
    static func hijri(_ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar; f.locale = .app; f.dateStyle = .long
        return f.string(from: date)
    }

    var body: some View {
        Form {
            Section {} header: { hero }
            if !card.namePrefix.isEmpty {
                Section { row(tr("Prefix"), card.namePrefix, everywhere: .prefix) }
            }
            if !card.phoneNumbers.isEmpty {
                Section("Phone") {
                    ForEach(card.phoneNumbers, id: \.identifier) { row(Labels.title($0.label), $0.value.stringValue, ltr: true) }
                }
            }
            if !card.emailAddresses.isEmpty {
                Section("Email") {
                    ForEach(card.emailAddresses, id: \.identifier) { row(Labels.title($0.label), $0.value as String, ltr: true) }
                }
            }
            if !card.postalAddresses.isEmpty {
                Section("Address") {
                    ForEach(card.postalAddresses, id: \.identifier) {
                        row(Labels.title($0.label), CNPostalAddressFormatter.string(from: $0.value, style: .mailingAddress),
                            everywhere: .city, value: $0.value.city)
                    }
                }
            }
            PosterSection(person: person)
            Section("Details") {
                if !person.organization.isEmpty { row(tr("Company"), person.organization, everywhere: .company) }
                if !card.departmentName.isEmpty { row(tr("Department"), card.departmentName, everywhere: .department) }
                if !card.jobTitle.isEmpty { row(tr("Job Title"), card.jobTitle, everywhere: .job) }
                if !card.nameSuffix.isEmpty { row(tr("Name Suffix"), card.nameSuffix) }
                if !card.nickname.isEmpty { row(tr("Nickname"), card.nickname) }
                if !card.previousFamilyName.isEmpty { row(tr("Previous Last Name"), card.previousFamilyName) }
                let phonetic = [card.phoneticGivenName, card.phoneticMiddleName, card.phoneticFamilyName].filter { !$0.isEmpty }.joined(separator: " ")
                if !phonetic.isEmpty { row(tr("Name Pronunciation"), phonetic) }
                if card.isKeyAvailable(CNContactPhoneticOrganizationNameKey), !card.phoneticOrganizationName.isEmpty {
                    row(tr("Company Pronunciation"), card.phoneticOrganizationName)
                }
                if let b = card.birthday, let day = b.day, let month = b.month {
                    row(tr("Birthday"), [String(day), String(month), b.year.map(String.init)].compactMap { $0 }.joined(separator: "/"))
                }
                if let h = card.nonGregorianBirthday, let date = (h.calendar ?? Draft.hijriCalendar).date(from: h) {
                    row(tr("Hijri Birthday"), Self.hijri(date, h.calendar ?? Draft.hijriCalendar))
                }
                ForEach(card.socialProfiles, id: \.identifier) { p in
                    row(Labels.service(p.value.service), p.value.username.isEmpty ? p.value.urlString : p.value.username, ltr: true)
                }
                ForEach(card.instantMessageAddresses, id: \.identifier) { row(Labels.service($0.value.service), $0.value.username, ltr: true) }
                ForEach(card.urlAddresses, id: \.identifier) { row(Labels.title($0.label), $0.value as String, ltr: true) }
                ForEach(card.contactRelations, id: \.identifier) { row(Labels.title($0.label), $0.value.name) }
                ForEach(card.dates, id: \.identifier) { d in
                    row(Labels.title(d.label), [d.value.day, d.value.month, d.value.year].filter { $0 != NSDateComponentUndefined }.map(String.init).joined(separator: "/"))
                }
                LabeledContent("Groups") {
                    let names = person.groupIDs.compactMap { book.data.group($0)?.name }.sorted()
                    Text(names.isEmpty ? tr("None") : names.joined(separator: tr(", ")))
                }
                row(tr("Kept In"), book.data.account(person.accountID)?.name ?? "")
            }
            Section("Notes") {
                if let note { Text(note.isEmpty ? tr("No note.") : note).textSelection(.enabled).foregroundStyle(note.isEmpty ? .secondary : .primary) }
                else {
                    Button("Show Note") {
                        do { note = try book.backend.note(person.id) } catch { note = error.localizedDescription }
                    }.help("The note is read through the Contacts app")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var hero: some View {
        VStack(spacing: 12) {
            Avatar(person: person, size: 112)
            VStack(spacing: 4) {
                Text(person.name).font(.largeTitle.bold()).foregroundStyle(.primary).multilineTextAlignment(.center)
                let work = [card.jobTitle, person.organization].filter { !$0.isEmpty && $0 != person.name }.joined(separator: " · ")
                if !work.isEmpty { Text(work).font(.title3).foregroundStyle(.secondary) }
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    let phones = card.phoneNumbers.map(\.value.stringValue)
                    action(tr("Message"), "message.fill", "sms:", phones)
                    action(tr("Call"), "phone.fill", "tel:", phones)
                    action("FaceTime", "video.fill", "facetime:", phones)
                    action(tr("Mail"), "envelope.fill", "mailto:", card.emailAddresses.map { $0.value as String })
                }
            }
        }
        .textCase(nil).frame(maxWidth: .infinity).padding(.vertical, 12)
    }

    @ViewBuilder private func action(_ title: String, _ icon: String, _ scheme: String, _ values: [String]) -> some View {
        let label = Label(title, systemImage: icon)
        Group {
            if values.count > 1 {
                Menu { ForEach(values, id: \.self) { v in Button("\u{2066}\(v)\u{2069}") { open(scheme, v) } } } label: { label }
                    .menuIndicator(.hidden)
            } else {
                Button { if let v = values.first { open(scheme, v) } } label: { label }
            }
        }
        .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large).disabled(values.isEmpty).fixedSize()
    }

    private func open(_ scheme: String, _ value: String) {
        let target: String
        if scheme == "mailto:" { target = value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "" }
        else { target = (value.contains("+") ? "+" : "") + Normalize.digits(value) }
        if let url = URL(string: scheme + target) { openURL(url) }
    }

    private func row(_ title: String, _ value: String, ltr: Bool = false, everywhere field: ValueField? = nil, value shared: String? = nil) -> some View {
        LabeledContent(title) { Text(ltr ? "\u{2066}\(value)\u{2069}" : value).textSelection(.enabled) }
            .contextMenu {
                if let field, let v = shared ?? Optional(value), !field.key(v).isEmpty {
                    let count = book.data.people.count { field.holds($0.card, field.key(v)) }
                    Button("Change “\(v)” on All Cards (\(count))…", systemImage: "character.cursor.ibeam") { screen.sheet = .values(field, field.key(v)) }
                }
                Button("Copy", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(value, forType: .string)
                }
            }
    }
}

enum Labels {
    static let phone = [CNLabelPhoneNumberMobile, CNLabelPhoneNumberiPhone, CNLabelHome, CNLabelWork, CNLabelPhoneNumberMain, CNLabelOther]
    static let general = [CNLabelHome, CNLabelWork, CNLabelOther]
    static let web = [CNLabelURLAddressHomePage, CNLabelHome, CNLabelWork, CNLabelOther]
    static let date = [CNLabelDateAnniversary, CNLabelOther]
    static let relation = [CNLabelContactRelationFather, CNLabelContactRelationMother, CNLabelContactRelationSpouse,
                           CNLabelContactRelationSon, CNLabelContactRelationDaughter, CNLabelContactRelationBrother,
                           CNLabelContactRelationSister, CNLabelContactRelationFriend, CNLabelContactRelationManager,
                           CNLabelContactRelationAssistant, CNLabelContactRelationPartner, CNLabelOther]
    static let social = ["X", CNSocialProfileServiceFacebook, CNSocialProfileServiceLinkedIn, "Instagram", "Snapchat", "TikTok",
                         "YouTube", "GitHub", CNSocialProfileServiceFlickr]
    static let messaging = ["WhatsApp", "Telegram", "Signal", CNInstantMessageServiceSkype, CNInstantMessageServiceFacebook,
                            CNInstantMessageServiceQQ, "WeChat"]
    static func service(_ s: String) -> String { s == CNSocialProfileServiceTwitter ? "X" : s.isEmpty ? tr("other") : s }
    static func title(_ label: String?) -> String {
        switch label {
        case CNLabelPhoneNumberMobile: tr("mobile")
        case CNLabelPhoneNumberiPhone: "iPhone"
        case CNLabelPhoneNumberMain: tr("main")
        case CNLabelHome: tr("home")
        case CNLabelWork: tr("work")
        case CNLabelOther, nil, "": tr("other")
        case CNLabelURLAddressHomePage: tr("homepage")
        case CNLabelDateAnniversary: tr("anniversary")
        case CNLabelContactRelationFather: tr("father")
        case CNLabelContactRelationMother: tr("mother")
        case CNLabelContactRelationSpouse: tr("spouse")
        case CNLabelContactRelationSon: tr("son")
        case CNLabelContactRelationDaughter: tr("daughter")
        case CNLabelContactRelationBrother: tr("brother")
        case CNLabelContactRelationSister: tr("sister")
        case CNLabelContactRelationFriend: tr("friend")
        case CNLabelContactRelationManager: tr("manager")
        case CNLabelContactRelationAssistant: tr("assistant")
        case CNLabelContactRelationPartner: tr("partner")
        case let l?: CNLabeledValue<NSString>.localizedString(forLabel: l)
        }
    }
}

struct ManyView: View {
    @Environment(Screen.self) private var screen
    let people: [Person]
    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: -22) { ForEach(people.prefix(5)) { Avatar(person: $0, size: 72).overlay(Circle().stroke(.background, lineWidth: 3)) } }
            VStack(spacing: 4) {
                Text("\(people.count) Selected").font(.largeTitle.bold())
                Text("Do one thing to all of them, or drag them to a group.").foregroundStyle(.secondary)
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    GroupMenu(people: people).fixedSize()
                    Button("Edit Fields…", systemImage: "square.and.pencil") { screen.sheet = .bulk(people) }
                    Button("Merge", systemImage: "arrow.triangle.merge") {
                        screen.sheet = .merge(people)
                    }
                    Button("Delete", systemImage: "trash", role: .destructive) { screen.question = .delete(people) }
                }.buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
            }
        }
        .padding()
        .toolbar {
            ToolbarItem {
                Menu { PeopleActions(people: people) } label: { Label("More", systemImage: "ellipsis") }.menuIndicator(.hidden)
            }
        }
    }
}
