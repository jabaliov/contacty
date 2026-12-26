import Contacts
import SwiftUI
import UniformTypeIdentifiers

struct SheetContent: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    let sheet: Sheet
    var body: some View {
        switch sheet {
        case .newCard:
            let scope = screen.scope ?? .all
            let home: String = switch scope {
            case .account(let id): id
            case .group(let id): book.data.group(id)?.accountID ?? book.homeAccountID
            default: book.homeAccountID
            }
            let groups: Set<String> = if case .group(let id) = scope { [id] } else { [] }
            let place = book.placeNames(scope)
            var draft = Draft(accountID: home, groups: groups, organization: place.company)
            let _ = { draft.department = place.department; draft.job = place.job }()
            CardEditor(person: nil, draft: draft)
        case .edit(let p): EditLoader(person: p)
        case .newGroup(let people): GroupSheet(people: people)
        case .renameGroup(let g):
            NameSheet(title: tr("Rename Group"), prompt: tr("Group name"), text: g.name) { await book.renameGroup(g, to: $0) }
        case .renameCompany(let c):
            NameSheet(title: tr("Rename the Company on \(c.count) Cards"), prompt: tr("Company name"), text: c.name) { name in
                await book.renameCompany(c, to: name)
                // Stay on the company under its new name.
                let id = Normalize.text(name)
                if screen.scope == .company(c.id), id != c.id, book.companies.contains(where: { $0.id == id }) { screen.scope = .company(id) }
            }
        case .merge(let people): MergeView(people: people, reason: tr("Selected cards"), inSheet: true).frame(width: 560, height: 620)
        case .values(let field, let key): ValuesSheet(field: field, chosen: key)
        case .emailCompany: EmailCompanySheet()
        case .phonePrefix: PhonePrefixSheet()
        case .groupField(let g, let f): GroupFieldSheet(group: g, field: f)
        case .setPrefix(let people):
            NameSheet(title: tr("Prefix for \(people.count) Cards"), prompt: tr("Leave empty to remove the prefix"),
                      text: Set(people.map(\.card.namePrefix)).count == 1 ? people[0].card.namePrefix : "",
                      suggestions: book.prefixes.map(\.name), pick: tr("Choose an existing prefix"), allowEmpty: true) { await book.setPrefix($0, for: people) }
        case .bulk(let people): BulkEditor(people: people)
        case .setCompany(let people):
            NameSheet(title: tr("Company for \(people.count) Cards"), prompt: tr("Leave empty to remove the company"),
                      text: Set(people.map(\.organization)).count == 1 ? people[0].organization : "",
                      suggestions: book.companies.map(\.name), allowEmpty: true) { await book.setCompany($0, for: people) }
        }
    }
}

struct NameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let prompt: String
    @State var text: String
    var suggestions: [String] = []
    var pick = tr("Choose an existing company")
    var allowEmpty = false
    let save: (String) async -> Void
    @State private var finished = false

    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { allowEmpty || !clean.isEmpty }

    /// Return reaches both the field and the default button, so only the first one counts.
    private func finish() {
        guard ready, !finished else { return }
        finished = true
        let name = clean
        dismiss()
        Task { await save(name) }
    }

    var body: some View {
        Form {
            Section(title) {
                TextField("Name", text: $text, prompt: Text(prompt))
                if !suggestions.isEmpty {
                    Menu(pick) { ForEach(suggestions, id: \.self) { s in Button(s) { text = s } } }
                }
            }
        }
        .onSubmit(finish)
        .formStyle(.grouped).frame(width: 420).fixedSize(horizontal: false, vertical: true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: finish).keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
    }
}

struct GroupSheet: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.dismiss) private var dismiss
    let people: [Person]
    @State private var name = ""
    @State private var account = ""
    @State private var finished = false

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !clean.isEmpty && !account.isEmpty }

    private func finish() {
        guard ready, !finished else { return }
        finished = true
        let name = clean
        dismiss()
        Task { await book.createGroup(name, in: account, with: people) }
    }

    var body: some View {
        Form {
            Section(people.isEmpty ? tr("New Group") : tr("New Group from \(people.count) Cards")) {
                TextField("Name", text: $name, prompt: Text("Example: Family"))
                Picker("Account", selection: $account) { ForEach(book.data.accounts) { Text($0.name).tag($0.id) } }
            }
        }
        .onSubmit(finish)
        .formStyle(.grouped).frame(width: 420).fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let first = people.first { account = first.accountID }
            else if case .account(let id) = screen.scope { account = id }
            else { account = book.homeAccountID }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Create", action: finish).keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }
    }
}

/// Reads the newest version of the card before editing, so a stale copy never overwrites a change made on the phone.
struct EditLoader: View {
    @Environment(Book.self) private var book
    @Environment(\.dismiss) private var dismiss
    let person: Person
    @State private var draft: Draft?
    var body: some View {
        if let draft { CardEditor(person: person, draft: draft) }
        else {
            ProgressView().frame(width: 200, height: 120).onAppear {
                do {
                    var d = Draft(card: try book.backend.fullCard(person.id), person: person)
                    d.readNote(person.id, book.backend)
                    draft = d
                }
                catch { book.message = error.localizedDescription; dismiss() }
            }
        }
    }
}

/// A text field that also offers the values already used on other cards.
struct SuggestField: View {
    let title: String
    @Binding var text: String
    let suggestions: [Company]
    var prompt: String?
    /// Offers changing a value on every card, where a sheet can be opened.
    var field: ValueField?
    /// Values used close by, such as the departments of the card's company. Shown first.
    var nearby: [Company] = []
    var nearbyTitle: String?
    /// Offers clearing the field, where an empty field would mean "leave as is".
    var clear: (() -> Void)?
    @Environment(Screen.self) private var screen

    /// What matches the typed text comes first.
    private var ordered: [Company] {
        let typed = Snapshot.prefixKey(text)
        let first = typed.isEmpty || suggestions.contains { $0.id == typed } ? [] : suggestions.filter { $0.id.contains(typed) }
        let ids = Set(first.map(\.id))
        return Array((first + suggestions.filter { !ids.contains($0.id) }).prefix(60))
    }
    private var closeBy: [Company] {
        var seen = Set<String>()
        return nearby.filter { seen.insert($0.id).inserted }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: $text, prompt: prompt.map { Text($0) }).labelsHidden()
                if !suggestions.isEmpty || clear != nil {
                    Menu {
                        let close = closeBy
                        if let nearbyTitle, !close.isEmpty {
                            Section(nearbyTitle) {
                                ForEach(close) { s in Button("\(s.name)  (\(s.count))") { text = s.name } }
                            }
                        }
                        Section(close.isEmpty || nearbyTitle == nil ? "" : tr("All Values")) {
                            ForEach(ordered) { s in
                                Button("\(s.name)  (\(s.count))") { text = s.name }
                            }
                        }
                        if let clear {
                            Divider()
                            Button("Clear from All Selected Cards", role: .destructive, action: clear)
                        }
                        if let field {
                            Divider()
                            Button("Change a Value on All Cards…") {
                                let key = field.key(text)
                                screen.sheet = .values(field, suggestions.contains { $0.id == key } ? key : nil)
                            }
                        }
                    } label: { Image(systemName: "chevron.down.circle.fill").foregroundStyle(.secondary) }
                        .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
                        .help("Choose from Existing")
                }
            }
        }
    }
}

/// The fields of a card. Used in the window in edit mode, and in the sheet for a new card.
struct CardForm: View {
    @Environment(Book.self) private var book
    @Binding var draft: Draft
    @State private var showPhonetic = false
    let isNew: Bool
    var inWindow = false
    var person: Person?
    @State private var pickingPhoto = false
    @State private var photoError = false

    var body: some View {
        Form {
            Section("Photo") { photo }
            if let person { PosterSection(person: person) }
            Section("Name") {
                SuggestField(title: tr("Prefix"), text: $draft.prefix, suggestions: book.prefixes, prompt: tr("Example: Dr."), field: inWindow ? .prefix : nil)
                TextField("First Name", text: $draft.given)
                TextField("Middle Name", text: $draft.middle)
                TextField("Last Name", text: $draft.family)
                TextField("Previous Last Name", text: $draft.previousFamily)
                // Shown after the name, like "الابن" or "PhD". Cards from phones often hold a job title here.
                LabeledContent("Name Suffix") {
                    HStack(spacing: 6) {
                        TextField("Name Suffix", text: $draft.suffix, prompt: Text("Shown after the name")).labelsHidden()
                        if !draft.suffix.trimmingCharacters(in: .whitespaces).isEmpty, draft.job.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button("Move It to the Job Title", systemImage: "arrow.down.to.line") {
                                draft.job = draft.suffix.trimmingCharacters(in: .whitespaces); draft.suffix = ""
                            }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Move It to the Job Title")
                        }
                    }
                }
                TextField("Nickname", text: $draft.nickname)
                DisclosureGroup("Pronunciation", isExpanded: $showPhonetic) {
                    TextField("First Name Pronunciation", text: $draft.phoneticGiven)
                    TextField("Middle Name Pronunciation", text: $draft.phoneticMiddle)
                    TextField("Last Name Pronunciation", text: $draft.phoneticFamily)
                    TextField("Company Pronunciation", text: $draft.phoneticOrganization)
                }
            }
            Section("work") {
                SuggestField(title: tr("Company"), text: $draft.organization, suggestions: book.companies, field: inWindow ? .company : nil)
                let here = book.companyTree.lazy.flatMap(\.companies).first { $0.id == Normalize.text(draft.organization) }
                let unit = here?.departments.first { $0.id == ValueField.department.key(draft.department) }
                SuggestField(title: tr("Department"), text: $draft.department, suggestions: book.facetValues[.field(.department)] ?? [],
                             field: inWindow ? .department : nil,
                             nearby: here?.departments.map(\.department) ?? [], nearbyTitle: here.map { tr("At \($0.company.name)") })
                SuggestField(title: tr("Job Title"), text: $draft.job, suggestions: book.facetValues[.field(.job)] ?? [],
                             field: inWindow ? .job : nil,
                             nearby: unit?.jobs ?? (here.map { $0.jobs + $0.departments.flatMap(\.jobs) } ?? []),
                             nearbyTitle: unit.map { tr("In \($0.department.name)") } ?? here.map { tr("At \($0.company.name)") })
                Toggle("This card is for a company, not a person", isOn: $draft.isCompany)
            }
            fields(tr("Phone"), $draft.phones, Labels.phone, tr("Add Phone Number"))
            fields(tr("Email"), $draft.emails, Labels.general, tr("Add Email"))
            fields(tr("Websites"), $draft.urls, Labels.web, tr("Add Website"))
            Section("Addresses") {
                ForEach($draft.addresses) { $a in
                    HStack {
                        labelPicker($a.label, Labels.general)
                        Spacer()
                        removeButton { draft.addresses.removeAll { $0.id == a.id } }
                    }
                    TextField("Street", text: $a.street)
                    TextField("City", text: $a.city)
                    TextField("State", text: $a.state)
                    TextField("Postal Code", text: $a.postalCode)
                    TextField("Country", text: $a.country)
                }
                Button("Add Address", systemImage: "plus") { draft.addresses.append(AddressField(label: CNLabelHome)) }.buttonStyle(.borderless)
            }
            Section("Birthday") {
                Toggle("Add Birthday", isOn: $draft.hasBirthday)
                if draft.hasBirthday {
                    DatePicker("Date", selection: $draft.birthday, displayedComponents: .date)
                        .environment(\.calendar, Calendar(identifier: .gregorian))
                    Toggle("Keep the Year", isOn: $draft.birthdayHasYear)
                }
                Toggle("Add Hijri Date", isOn: $draft.hasHijri)
                if draft.hasHijri {
                    DatePicker("Hijri Date", selection: $draft.hijri, displayedComponents: .date)
                        .environment(\.calendar, Draft.hijriCalendar)
                }
            }
            Section("Other Dates") {
                ForEach($draft.dates) { $d in
                    HStack {
                        labelPicker($d.label, Labels.date)
                        DatePicker("Date", selection: $d.date, displayedComponents: .date).labelsHidden()
                            .environment(\.calendar, Calendar(identifier: .gregorian))
                        Toggle("With year", isOn: $d.hasYear).toggleStyle(.checkbox)
                        Spacer()
                        removeButton { draft.dates.removeAll { $0.id == d.id } }
                    }
                }
                Button("Add Date", systemImage: "plus") { draft.dates.append(DateField(label: CNLabelDateAnniversary)) }.buttonStyle(.borderless)
            }
            Section("Related People") {
                ForEach($draft.relations) { $f in
                    HStack {
                        labelPicker($f.label, Labels.relation)
                        TextField("Name", text: $f.value).labelsHidden()
                        removeButton { draft.relations.removeAll { $0.id == f.id } }
                    }
                }
                Button("Add Related Person", systemImage: "plus") { draft.relations.append(Field(label: CNLabelContactRelationFriend, value: "")) }
                    .buttonStyle(.borderless)
            }
            accounts(tr("Social Profiles"), $draft.social, Labels.social, tr("Add Profile"), prompt: tr("User name or link"))
            accounts(tr("Messaging"), $draft.messaging, Labels.messaging, tr("Add Messaging Account"), prompt: tr("User name or number"))
            Section("Notes") {
                if let note = draft.note {
                    TextEditor(text: Binding { note } set: { draft.note = $0 })
                        .font(.body).frame(minHeight: 90).scrollContentBackground(.hidden)
                } else if let problem = draft.noteProblem {
                    Text(problem).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading the note…").foregroundStyle(.secondary) }
                }
            }
            Section("Groups") {
                if isNew {
                    Picker("Account", selection: $draft.accountID) { ForEach(book.data.accounts) { Text($0.name).tag($0.id) } }
                        .onChange(of: draft.accountID) { draft.groups = [] }
                }
                let groups = book.data.account(draft.accountID)?.groups ?? []
                if groups.isEmpty { Text("This account has no groups.").foregroundStyle(.secondary) }
                ForEach(groups) { g in
                    Toggle(g.name, isOn: Binding { draft.groups.contains(g.id) } set: { on in
                        if on { draft.groups.insert(g.id) } else { draft.groups.remove(g.id) }
                    })
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $pickingPhoto, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = Photo.prepare(url) { draft.image = data } else { photoError = true }
        }
        .alert(tr("Could not read the picture."), isPresented: $photoError) { Button("OK") {} }
    }

    private var photo: some View {
        HStack(spacing: 14) {
            Group {
                if let data = draft.image, let image = NSImage(data: data) { Image(nsImage: image).resizable().scaledToFill() }
                else { Image(systemName: "person.crop.circle.fill").resizable().foregroundStyle(.tertiary) }
            }.frame(width: 72, height: 72).clipShape(.circle)
            Button(draft.image == nil ? tr("Add Photo…") : tr("Change Photo…")) { pickingPhoto = true }
            if draft.image != nil { Button("Remove", role: .destructive) { draft.image = nil } }
        }
    }

    private func fields(_ title: String, _ list: Binding<[Field]>, _ labels: [String], _ add: String) -> some View {
        Section(title) {
            ForEach(list) { $f in
                HStack {
                    labelPicker($f.label, labels)
                    // An invisible left-to-right mark keeps "055 000 0001" in its order in a right-to-left layout.
                    TextField(title, text: Binding { "\u{200E}" + f.value } set: { f.value = $0.replacingOccurrences(of: "\u{200E}", with: "") })
                        .labelsHidden().environment(\.layoutDirection, .leftToRight).multilineTextAlignment(.leading)
                    removeButton { list.wrappedValue.removeAll { $0.id == f.id } }
                }
            }
            Button(add, systemImage: "plus") { list.wrappedValue.append(Field(label: labels[0], value: "")) }.buttonStyle(.borderless)
        }
    }

    private func accounts(_ title: String, _ list: Binding<[AccountField]>, _ services: [String], _ add: String, prompt: String) -> some View {
        Section(title) {
            ForEach(list) { $f in
                HStack {
                    Picker("Service", selection: $f.service) {
                        ForEach(services.contains(Labels.service(f.service)) ? services : services + [f.service], id: \.self) { Text(Labels.service($0)).tag($0) }
                    }.labelsHidden().fixedSize()
                    TextField(title, text: Binding { "\u{200E}" + f.user } set: { f.user = $0.replacingOccurrences(of: "\u{200E}", with: "") },
                              prompt: Text(prompt))
                        .labelsHidden().environment(\.layoutDirection, .leftToRight).multilineTextAlignment(.leading)
                    removeButton { list.wrappedValue.removeAll { $0.id == f.id } }
                }
            }
            Button(add, systemImage: "plus") { list.wrappedValue.append(AccountField(service: services[0], user: "")) }.buttonStyle(.borderless)
        }
    }

    private func labelPicker(_ label: Binding<String>, _ standard: [String]) -> some View {
        Picker("Label", selection: label) {
            // A custom label from the phone is kept as an extra choice.
            ForEach(standard.contains(label.wrappedValue) ? standard : standard + [label.wrappedValue], id: \.self) { Text(Labels.title($0)).tag($0) }
        }.labelsHidden().fixedSize()
    }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button("Remove", systemImage: "minus.circle.fill", role: .destructive, action: action)
            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red)
    }
}

/// A new card, or a card edited from the problems view.
struct CardEditor: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.dismiss) private var dismiss
    let person: Person?
    @State var draft: Draft
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        CardForm(draft: $draft, isNew: person == nil, person: person)
            .onSubmit(save)
            .frame(width: 540, height: 640)
            .disabled(book.busy)
            .alert(tr("The Card Was Not Saved"), isPresented: Binding { error != nil } set: { if !$0 { error = nil } }) { Button("OK") {} } message: { Text(error ?? "") }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).keyboardShortcut(.defaultAction).disabled(draft.isEmpty || book.busy) }
            }
    }

    private func save() {
        guard !saving, !draft.isEmpty, !book.busy else { return }
        saving = true
        Task {
            defer { saving = false }
            if let id = await book.save(draft, editing: person) {
                dismiss()
                if book.data.people(in: screen.scope ?? .all).contains(where: { $0.id == id }) { screen.selection = [id] }
            } else {
                error = book.message
                book.message = nil
            }
        }
    }
}

/// The chosen card in edit mode. Changes are saved on Return or ⌘S, and by themselves when another card is chosen.
struct InlineEditor: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    let person: Person
    @State private var draft: Draft?
    @State private var base: Draft?
    @State private var failure: String?

    private var dirty: Bool {
        guard let draft, let base else { return false }
        return !draft.same(as: base)
    }

    var body: some View {
        Group {
            if let current = draft {
                CardForm(draft: Binding { current } set: { draft = $0; remember() }, isNew: false, inWindow: true, person: person)
                    .onSubmit(saveNow)
                    .disabled(book.busy)
                    .safeAreaInset(edge: .bottom) { if dirty { bar } }
            } else if let failure {
                ContentUnavailableView("Could Not Open the Card", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else {
                ProgressView()
            }
        }
        .task { load() }
        .onChange(of: screen.typed) { if let typed = screen.typed { draft?.job = typed; remember() } }
        .onChange(of: book.travels) { screen.unsaved = nil; load() }
        .onDisappear { screen.saveUnsaved(book) }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            Label("Unsaved changes. They are saved by themselves when you choose another card.", systemImage: "pencil.circle")
                .foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            Button("Ignore") { draft = base; remember() }.keyboardShortcut(.cancelAction)
            Button("Save", action: saveNow).keyboardShortcut("s").buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .padding(12)
    }

    private func load() {
        do {
            let fresh = Draft(card: try book.backend.fullCard(person.id), person: person)
            (draft, base) = (fresh, fresh)
            // The note comes through the Contacts app, which is slower, so the form shows first.
            let id = person.id
            Task {
                await Task.yield()
                var note = fresh
                note.readNote(id, book.backend)
                guard draft?.note == nil else { return }
                draft?.note = note.note; draft?.noteProblem = note.noteProblem; base?.note = note.note
                if let text = note.note { draft?.setLoadedNote(text); base?.setLoadedNote(text) }
            }
        } catch { failure = error.localizedDescription }
    }

    private func remember() {
        screen.unsaved = dirty ? (draft!, person.id) : nil
    }

    private func saveNow() {
        guard dirty, !book.busy, draft?.isEmpty == false else { return }
        Task {
            await screen.finishSaving(book)
            if book.message == nil { load() } else { remember() }
        }
    }
}

enum Photo {
    /// Contact photos sync to the phone, so large pictures are scaled down first.
    static func prepare(_ url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1024] as CFDictionary) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }
}
