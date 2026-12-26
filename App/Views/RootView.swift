import Contacts
import SwiftUI
import UniformTypeIdentifiers

struct RootView: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.scenePhase) private var phase
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var screen = screen
        Group {
            if book.access == .granted {
                // Sample data only: the values window on its own, since a sheet cannot be captured.
                if Launch.demo, CommandLine.arguments.contains("--bulk-alone") {
                    NavigationStack { BulkEditor(people: Array(book.data.people.filter { ["Horizon School", "مدارس الأفق"].contains($0.organization) })) }.appLanguage()
                } else if Launch.demo, let i = CommandLine.arguments.firstIndex(of: "--values-alone"),
                   let f = ValueField(rawValue: CommandLine.arguments[i + 1]) {
                    NavigationStack { ValuesSheet(field: f, chosen: f.key(CommandLine.arguments[i + 2])) }.appLanguage().frame(width: 600, height: 680)
                } else if Launch.demo, let i = CommandLine.arguments.firstIndex(of: "--sheet-alone") {
                    NavigationStack {
                        switch CommandLine.arguments[i + 1] {
                        case "email": EmailCompanySheet(chosen: ["example.com"])
                        case "phone": PhonePrefixSheet(chosen: ["05", "966"])
                        case "update": VStack(spacing: 0) { UpdateNotice(); SidebarFooter() }.frame(width: 240)
                        default: if let g = book.data.group("g2") { GroupFieldSheet(group: g, field: .company) }
                        }
                    }.appLanguage()
                } else { workspace.modifier(UpdateOffer()) }
            } else { Welcome() }
        }
        .task {
            await book.start()
            await book.recover()
            // Sample data only: open a state directly, for checking the window without clicking.
            if Launch.demo {
                let args = CommandLine.arguments, value = Launch.value
                if let prefix = value("--prefix") { screen.prefix = prefix }
                if let name = value("--open") { screen.selection = Set(book.data.people(in: .all, query: name).prefix(1).map(\.id)) }
                if let name = value("--select") { screen.selection = Set(book.data.people(in: .all, query: name).map(\.id)) }
                if args.contains("--edit") { screen.editing = true }
                if args.contains("--issues") { screen.scope = .issues; screen.issueID = book.issues.first?.id }
                if let tab = value("--settings").flatMap(SettingsTab.init) { screen.settingsTab = tab; openSettings() }
                if let topic = value("--help-topic").flatMap(HelpTopic.init) { screen.helpTopic = topic; openWindow(id: "help") }
                if let f = value("--values").flatMap(ValueField.init) { screen.sheet = .values(f, f.key(value("--pick") ?? "")) }
                if let text = value("--type"), let id = screen.selection.first, let p = book.data.people.first(where: { $0.id == id }) {
                    // Stands for typing into the open card, to show the unsaved-changes bar.
                    try? await Task.sleep(for: .seconds(1))
                    var d = Draft(card: try! book.backend.fullCard(id), person: p)
                    d.job = text
                    screen.unsaved = (d, id)
                    screen.typed = text
                }
            }
            if CommandLine.arguments.contains("--selfcheck") {
                if book.access == .unknown { await book.requestAccess() }
                if book.access == .granted { await SelfCheck.run(book) }
            }
        }
        .onChange(of: phase) { if phase == .active, book.access != .granted { Task { await book.start() } } }
        .onReceive(NotificationCenter.default.publisher(for: .CNContactStoreDidChange).receive(on: RunLoop.main)) { _ in book.storeChanged() }
        .sheet(item: $screen.sheet) { SheetContent(sheet: $0).appLanguage() }
        .fileImporter(isPresented: $screen.importing, allowedContentTypes: [.vCard]) { result in
            guard case .success(let url) = result else { return }
            Task { await book.importCards(url, into: targetAccount) }
        }
        .alert("Contacty", isPresented: Binding { book.message != nil && screen.sheet == nil } set: { if !$0 { book.message = nil } }) {
            Button("OK") {}
        } message: { Text(book.message ?? "") }
        .modifier(Questions())
    }

    private var targetAccount: String {
        if case .account(let id) = screen.scope { return id }
        return book.homeAccountID
    }

    private var workspace: some View {
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 340)
        } content: {
            Group {
                if screen.scope == .issues { IssueList() } else { PeopleList() }
            }.navigationSplitViewColumnWidth(min: 280, ideal: 330, max: 480)
        } detail: {
            Detail()
        }
    }
}

struct Welcome: View {
    @Environment(Book.self) private var book
    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 128, height: 128)
            Text("Your contacts, the way you like them").font(.largeTitle.bold())
            Text("Contacty shows the contacts synced with your iPhone and edits them directly. They stay on your Mac and in your own accounts.")
                .font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            Button { Task { await book.requestAccess() } } label: {
                Text(book.access == .unknown ? tr("Allow Access to Contacts") : tr("Open Privacy Settings")).padding(.horizontal, 10)
            }
            .buttonStyle(.glassProminent).controlSize(.extraLarge).padding(.top, 8)
            if book.access == .denied {
                Text("Access is off. Turn Contacty on in Privacy & Security, then Contacts.").foregroundStyle(.secondary)
            }
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Settings and help, always in sight.
private struct SidebarFooter: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        HStack(spacing: 4) {
            SettingsLink { Label("Settings", systemImage: "gearshape") }.help("Settings (⌘,)")
            Spacer()
            Button("Help", systemImage: "questionmark.circle") { openWindow(id: "help") }.labelStyle(.iconOnly).help("Contacty Help")
        }
        .buttonStyle(.borderless).foregroundStyle(.secondary).padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// A new version, on a solid color so it is never lost among the rows behind it.
private struct UpdateNotice: View {
    @Environment(Updates.self) private var updates
    var body: some View {
        switch updates.state {
        case .available(let version):
            card(Color.accentColor) {
                Label("Update Available", systemImage: "arrow.down.circle.fill").font(.headline)
                Text("Contacty \(version) is ready to install.").font(.callout)
                Button { Task { await updates.install() } } label: {
                    Text("Update Now").fontWeight(.semibold).foregroundStyle(Color.accentColor).frame(maxWidth: .infinity).padding(.vertical, 6)
                        .background(.white, in: .capsule).contentShape(.capsule)
                }.buttonStyle(.plain)
                Link("What’s New", destination: Updates.page).font(.callout).underline().foregroundStyle(.white).frame(maxWidth: .infinity)
            }
        case .installing:
            card(Color.accentColor) {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
                    Text("Installing the update…").font(.headline)
                }
                Text("Contacty will open again by itself.").font(.callout)
            }
        case .failed(let why):
            card(Color(nsColor: .systemRed).mix(with: .black, by: 0.25)) {
                Label("Update Problem", systemImage: "exclamationmark.triangle.fill").font(.headline)
                Text(why).font(.callout)
                HStack {
                    Button("Check Again") { Task { await updates.check() } }
                    Spacer()
                    Link("Open GitHub", destination: Updates.page)
                }.buttonStyle(.plain).font(.callout.weight(.semibold)).underline().foregroundStyle(.white)
            }
        default: EmptyView()
        }
    }

    private func card(_ color: Color, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            // No fixedSize here: it makes the whole window's content taller than the window, and the bar ends up below it.
            .foregroundStyle(.white).padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: .rect(cornerRadius: 14))
            .padding(.horizontal, 10).padding(.top, 10)
            .accessibilityElement(children: .contain)
    }
}

/// Asks once about each new version, so it is not missed. Waits while a sheet is open.
private struct UpdateOffer: ViewModifier {
    @Environment(Updates.self) private var updates
    @Environment(Screen.self) private var screen
    func body(content: Content) -> some View {
        content.alert("A New Version of Contacty Is Available", isPresented: Binding {
            updates.offer != nil && screen.sheet == nil
        } set: { if !$0 { updates.offer = nil } }, presenting: updates.offer) { _ in
            Button("Update Now") { Task { await updates.install() } }.keyboardShortcut(.defaultAction)
            Button("Later", role: .cancel) {}
        } message: { version in
            Text("You have \(Updates.current), and \(version) is ready. Contacty installs it and opens again by itself. Your contacts are not affected.")
        }
    }
}

struct Sidebar: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @AppStorage("showCompanies") private var showCompanies = true
    /// Open rows of the company tree, kept between launches.
    @AppStorage("openCompanyRows") private var openRows = ""
    private var expanded: Set<String> {
        get { Set(openRows.split(separator: "\n").map(String.init)) }
        nonmutating set { openRows = newValue.sorted().joined(separator: "\n") }
    }

    var body: some View {
        @Bindable var screen = screen
        List(selection: $screen.scope) {
            Section("Library") {
                row(tr("All Contacts"), "person.2", .all, book.data.people.count)
                row(tr("Not in a Group"), "tray", .ungrouped, book.data.people.count { $0.groupIDs.isEmpty })
                row(tr("No Phone Number"), "phone.down", .noPhone, book.data.people.count { !$0.hasPhone })
                row(tr("Birthdays"), "gift", .birthdays, book.data.people(in: .birthdays).count)
                row(tr("Issues"), "stethoscope", .issues, book.issues.count)
            }
            ForEach(book.data.accounts) { account in
                Section {
                    row(tr("All \(account.name)"), account.isLocal ? "laptopcomputer" : "cloud", .account(account.id),
                        book.data.people.count { $0.accountID == account.id })
                    ForEach(account.groups) { group in
                        row(group.name, "folder", .group(group.id), book.data.people.count { $0.groupIDs.contains(group.id) })
                            .dropDestination(for: String.self) { items, _ in
                                drop(items) { await book.add($0, to: group) }
                            }
                            .contextMenu {
                                Button("Rename…", systemImage: "pencil") { screen.sheet = .renameGroup(group) }
                                Menu("Convert To", systemImage: "arrow.triangle.swap") {
                                    ForEach(GroupFieldSheet.fields) { f in Button(f.title + "…") { screen.sheet = .groupField(group, f) } }
                                }
                                Button("Delete Group…", systemImage: "trash", role: .destructive) { screen.question = .deleteGroup(group) }
                            }
                    }
                } header: { Text(account.name) }
            }
            if !book.companyTree.isEmpty {
                Section("Companies", isExpanded: $showCompanies) {
                    ForEach(book.companyTree) { kind in
                        DisclosureGroup(isExpanded: open("k" + kind.id)) {
                            ForEach(kind.companies) { companyRow($0) }
                        } label: {
                            Label(kind.name, systemImage: kind.id == CompanyKind.others ? "ellipsis.circle" : "square.stack.3d.up")
                                .lineLimit(1).badge(kind.count).tag(Scope.kind(kind.id))
                                .help("\(kind.companies.count) companies, \(kind.count) contacts")
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // A bar, not an inset: long lists fade out under it instead of showing through the buttons.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 0) {
                if book.loaded, !book.data.accounts.contains(where: { !$0.isLocal }) { syncNotice }
                UpdateNotice()
                SidebarFooter()
            }
        }
        .toolbar {
            ToolbarItem {
                Button("New Group", systemImage: "folder.badge.plus") { screen.sheet = .newGroup([]) }.help("New Group")
            }
        }
    }

    private var syncNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Not Synced with Your iPhone", systemImage: "icloud.slash").font(.headline)
            Text("Turn on Contacts in iCloud on this Mac and on the iPhone with the same account.").font(.callout).foregroundStyle(.secondary)
            Button("Open iCloud Settings") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings")!)
            }.buttonStyle(.glass)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func open(_ key: String) -> Binding<Bool> {
        Binding { expanded.contains(key) } set: { if $0 { expanded.insert(key) } else { expanded.remove(key) } }
    }

    @ViewBuilder private func companyRow(_ node: CompanyNode) -> some View {
        let c = node.company
        let label = row(c.name, "building.2", .company(c.id), c.count)
            .dropDestination(for: String.self) { items, _ in drop(items) { await book.place($0, company: c.name, department: nil, job: nil) } }
            .contextMenu {
                Button("Rename Company…", systemImage: "pencil") { screen.sheet = .renameCompany(c) }
                MakeGroupButton(name: c.name) { book.data.people(in: .company(c.id)) }
                Button("Delete Company…", systemImage: "trash", role: .destructive) { screen.question = .removeCompany(c) }
            }
        if node.isEmpty { label } else {
            DisclosureGroup(isExpanded: open("c" + c.id)) {
                ForEach(node.departments) { unit in
                    let d = unit.department
                    let department = row(d.name, "rectangle.3.group", .place(company: c.id, department: d.id, job: nil), d.count)
                        .help("Department at \(c.name)")
                        .contextMenu { MakeGroupButton(name: d.name) { book.data.people(in: .place(company: c.id, department: d.id, job: nil)) } }
                        .dropDestination(for: String.self) { items, _ in
                            drop(items) { await book.place($0, company: c.name, department: d.name, job: nil) }
                        }
                    if unit.jobs.isEmpty { department } else {
                        DisclosureGroup(isExpanded: open("d" + c.id + "|" + d.id)) {
                            ForEach(unit.jobs) { jobRow($0, c, d) }
                        } label: { department }
                    }
                }
                ForEach(node.jobs) { jobRow($0, c, nil) }
            } label: { label }
        }
    }

    private func jobRow(_ j: Company, _ c: Company, _ d: Company?) -> some View {
        row(j.name, "person.text.rectangle", .place(company: c.id, department: d?.id ?? "", job: j.id), j.count)
            .contextMenu { MakeGroupButton(name: j.name) { book.data.people(in: .place(company: c.id, department: d?.id ?? "", job: j.id)) } }
            .help(d.map { tr("Job title at \($0.name)") } ?? tr("Job title at \(c.name)"))
            .dropDestination(for: String.self) { items, _ in
                drop(items) { await book.place($0, company: c.name, department: d?.name, job: j.name) }
            }
    }

    private func row(_ title: String, _ icon: String, _ scope: Scope, _ count: Int) -> some View {
        Label(title, systemImage: icon).lineLimit(1).badge(count).tag(scope)
    }

    @discardableResult private func drop(_ items: [String], _ action: @escaping ([Person]) async -> Void) -> Bool {
        let ids = Set(items.compactMap { $0.hasPrefix(dragPrefix) ? String($0.dropFirst(dragPrefix.count)) : nil })
        let people = book.data.people.filter { ids.contains($0.id) }
        guard !people.isEmpty else { return false }
        Task { await action(people) }
        return true
    }
}

let dragPrefix = "contacty-card:"

struct Avatar: View {
    @Environment(Book.self) private var book
    let person: Person
    let size: CGFloat
    @State private var photo: NSImage?
    static func tint(_ p: Person) -> Color {
        let palette: [Color] = [.blue, .teal, .indigo, .orange, .pink, .green, .purple, .brown]
        return palette[p.name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % palette.count]
    }
    var body: some View {
        Group {
            if person.hasPhoto, let photo {
                Image(nsImage: photo).resizable().scaledToFill()
            } else {
                Circle().fill(Self.tint(person).gradient).overlay {
                    if person.card.givenName.isEmpty && person.card.familyName.isEmpty && !person.organization.isEmpty {
                        Image(systemName: "building.2.fill").font(.system(size: size * 0.38))
                    } else {
                        Text(person.initials).font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                    }
                }.foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
        .task(id: "\(person.id) \(person.hasPhoto) \(book.version)") { photo = person.hasPhoto ? await book.photo(person.id) : nil }
    }
}

struct PeopleList: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen

    private var title: String {
        switch screen.scope ?? .all {
        case .all: tr("All Contacts")
        case .ungrouped: tr("Not in a Group")
        case .noPhone: tr("No Phone Number")
        case .birthdays: tr("Birthdays")
        case .issues: tr("Issues")
        case .account(let id): book.data.account(id)?.name ?? ""
        case .group(let id): book.data.group(id)?.name ?? ""
        case .company(let id): book.companies.first { $0.id == id }?.name ?? ""
        case .kind(let id): book.companyTree.first { $0.id == id }?.name ?? ""
        case .place(let c, let d, let j): book.placeTitle(c, d, j)
        }
    }

    var body: some View {
        @Bindable var screen = screen
        let people = screen.people(book)
        List(people, selection: $screen.selection) { p in
            HStack(spacing: 10) {
                Avatar(person: p, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.body.weight(.medium)).lineLimit(1)
                    let note = screen.scope == .birthdays ? birthdayNote(p) : p.subtitle
                    if !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            .padding(.vertical, 3)
            .itemProvider { NSItemProvider(object: (dragPrefix + p.id) as NSString) }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            let chosen = book.data.people.filter { ids.contains($0.id) }
            if !chosen.isEmpty { PeopleActions(people: chosen) }
        } primaryAction: { ids in
            if ids.count == 1 { screen.editing = true }
        }
        .onDeleteCommand { ask(people.filter { screen.selection.contains($0.id) }) }
        .overlay {
            if !book.loaded { ProgressView() }
            else if people.isEmpty {
                if !screen.query.isEmpty { ContentUnavailableView.search(text: screen.query) }
                else if screen.filtering {
                    ContentUnavailableView {
                        Label("No Results with These Filters", systemImage: "line.3.horizontal.decrease")
                    } actions: { Button("Clear Filters") { screen.clearFilters() } }
                } else {
                    ContentUnavailableView("No Contacts Here", systemImage: "person.crop.circle",
                                           description: Text("Drag cards to the group in the sidebar, or add a new contact."))
                }
            }
        }
        .searchable(text: $screen.query, isPresented: $screen.searching, placement: .toolbar, prompt: tr("Name, number or company"))
        .navigationTitle(title)
        .navigationSubtitle(tr("\(people.count) contacts") + activeFilters)
        .onChange(of: people.map(\.id)) { _, ids in
            let kept = screen.selection.intersection(ids)
            if kept != screen.selection { screen.selection = kept }
        }
        .toolbar {
            if let rename {
                ToolbarItem { Button("Rename", systemImage: "pencil") { screen.sheet = rename }.help("Rename “\(title)”") }
            }
            ToolbarItem { filterMenu }
            ToolbarItem {
                Button("New Contact", systemImage: "plus") { screen.sheet = .newCard }.help("New Contact")
            }
        }
    }

    private var rename: Sheet? {
        switch screen.scope {
        case .company(let id): book.companies.first { $0.id == id }.map { .renameCompany($0) }
        case .group(let id): book.data.group(id).map { .renameGroup($0) }
        default: nil
        }
    }

    private func shown(_ facet: Facet) -> String {
        guard let v = screen.facets[facet] else { return "" }
        if v.isEmpty { return tr("Without") }
        return book.facetValues[facet]?.first { $0.id == facet.key(v) }?.name ?? v
    }
    private var activeFilters: String {
        Facet.all.filter { screen.facets[$0] != nil }.map { " · \($0.title): \(shown($0))" }.joined()
    }

    private func ask(_ people: [Person]) { if !people.isEmpty { screen.question = .delete(people) } }

    private func birthdayNote(_ p: Person) -> String {
        let days = Snapshot.daysUntilBirthday(p)
        guard let b = p.card.birthday else { return "" }
        let when = days == 0 ? tr("Today") : days == 1 ? tr("Tomorrow") : tr("In \(days) days")
        return "\(b.day ?? 0)/\(b.month ?? 0) · \(when)"
    }

    private var filterMenu: some View {
        @Bindable var screen = screen
        return Menu {
            Picker("Sort", selection: $screen.sort) { ForEach(SortKey.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
            Toggle("Descending", isOn: $screen.descending)
            Section("Show") {
                ForEach(Condition.allCases) { c in
                    Toggle(c.title, isOn: Binding { screen.conditions.contains(c) } set: { on in
                        if on { screen.conditions.insert(c) } else { screen.conditions.remove(c) }
                    })
                }
            }
            Section("By") {
                ForEach(Facet.all.filter { !(book.facetValues[$0] ?? []).isEmpty }) { facet in
                    let values = book.facetValues[facet] ?? []
                    Menu(screen.facets[facet] == nil ? facet.title : "\(facet.title): \(shown(facet))") {
                        Picker(facet.title, selection: Binding { screen.facets[facet] } set: { screen.facets[facet] = $0 }) {
                            Text("All").tag(String?.none)
                            Text("No \(facet.title)").tag(String?.some(""))
                            ForEach(values.prefix(80)) { Text("\($0.name)  (\($0.count))").tag(String?.some($0.id)) }
                        }.pickerStyle(.inline)
                        if values.count > 80 { Text("The \(80) most common of \(values.count) values are shown. Search by name for the rest.") }
                    }
                }
            }
            Divider()
            Button("Unify Values…", systemImage: "character.cursor.ibeam") { screen.sheet = .values(.prefix, screen.prefix.map(Snapshot.prefixKey)) }
            Button("Company from Email…", systemImage: "envelope.badge") { screen.sheet = .emailCompany }
            Button("Phone Number Beginnings…", systemImage: "phone.badge.checkmark") { screen.sheet = .phonePrefix }
            if screen.filtering { Button("Clear Filters") { screen.clearFilters() } }
        } label: {
            Label("Filters and Sorting", systemImage: !screen.filtering ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
        }
        .menuIndicator(.hidden).help("Filters and Sorting")
    }
}

/// Actions shared by the context menu, the card's menu and the multiple-selection panel.
struct PeopleActions: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    let people: [Person]

    var body: some View {
        if people.count == 1, !screen.editing || screen.selection != [people[0].id] {
            Button("Edit", systemImage: "pencil") {
                if screen.scope == .issues { screen.sheet = .edit(people[0]) } else { screen.selection = [people[0].id]; screen.editing = true }
            }
        }
        GroupMenu(people: people)
        Button("Edit Fields…", systemImage: "square.and.pencil") { screen.sheet = .bulk(people) }
        Button("Set Company…", systemImage: "building.2") { screen.sheet = .setCompany(people) }
        Button("Set Prefix…", systemImage: "textformat") { screen.sheet = .setPrefix(people) }
        if book.backend.canUsePosters {
            Button(people.count == 1 ? tr("Contact Info Poster") : tr("Contact Info Poster…"), systemImage: "person.text.rectangle") {
                if people.count == 1 { Task { await book.makeCallerPosters(people) } } else { screen.question = .callerPosters(people) }
            }
        }
        if people.count > 1 {
            Button("Merge into One Card…", systemImage: "arrow.triangle.merge") {
                screen.sheet = .merge(people)
            }
        }
        if !book.numbersToUnify(people).isEmpty {
            Button("Convert Numbers to \u{200E}+966…", systemImage: "phone.badge.checkmark") { screen.question = .unify(people) }
        }
        Divider()
        Menu("Export", systemImage: "square.and.arrow.up") {
            Button("vCard Card…") { screen.export(people, book, csv: false) }
            Button("CSV Table…") { screen.export(people, book, csv: true) }
        }
        Divider()
        Button("Delete…", systemImage: "trash", role: .destructive) { screen.question = .delete(people) }
    }
}

struct GroupMenu: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    let people: [Person]
    var body: some View {
        let accounts = Set(people.map(\.accountID))
        let groups = book.data.accounts.filter { accounts.contains($0.id) }.flatMap(\.groups)
        Menu("Groups", systemImage: "folder") {
            ForEach(groups) { g in
                let inside = people.allSatisfy { $0.groupIDs.contains(g.id) }
                Toggle(g.name, isOn: Binding { inside } set: { on in
                    Task { if on { await book.add(people, to: g) } else { await book.remove(people, from: g) } }
                })
            }
            Divider()
            Button("New Group from Selection…", systemImage: "folder.badge.plus") { screen.sheet = .newGroup(people) }
        }
    }
}

struct Questions: ViewModifier {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen

    private var title: String {
        switch screen.question {
        case .delete(let p): p.count == 1 ? tr("Delete “\(p[0].name)”?") : tr("Delete \(p.count) contacts?")
        case .deleteGroup(let g): tr("Delete the group “\(g.name)”?")
        case .removeCompany(let c): tr("Delete the company “\(c.name)”?")
        case .unify: tr("Convert mobile numbers to the international form?")
        case .repairAll(let kind, let p): tr("Repair \(p.count) cards? (\(kind.title))")
        case .detach(_, let owner): tr("Does it belong to “\(owner.name)” alone?")
        case .removeValue(let i): i.kind == .badPhone ? tr("Delete only this number?") : tr("Delete only this email?")
        case .callerPosters(let p): tr("Info posters for \(p.count) cards?")
        case nil: ""
        }
    }

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding { screen.question != nil } set: { if !$0 { screen.question = nil } },
                      presenting: screen.question) { q in
            switch q {
            case .delete(let people):
                Button("Delete", role: .destructive) { Task { await book.delete(people) } }
            case .deleteGroup(let g):
                Button("Delete Group", role: .destructive) {
                    if screen.scope == .group(g.id) { screen.scope = .all }
                    Task { await book.deleteGroup(g) }
                }
            case .removeCompany(let c):
                Button("Delete Company", role: .destructive) {
                    if screen.scope == .company(c.id) { screen.scope = .all }
                    Task { await book.removeCompany(c) }
                }
            case .repairAll(let kind, let people):
                Button("Repair All") { Task { await book.repair(kind, people) } }
            case .detach(let issue, let owner):
                Button("Yes, Remove It from the Others", role: .destructive) { Task { await book.detach(issue, owner: owner) } }
            case .removeValue(let issue):
                Button(issue.kind == .badPhone ? tr("Delete Number") : tr("Delete Email"), role: .destructive) { Task { await book.removeValue(issue) } }
            case .callerPosters(let people):
                Button("Create Posters") { Task { await book.makeCallerPosters(people) } }
            case .unify(let people):
                Button("Convert") { Task { await book.unifyNumbers(people) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { q in
            switch q {
            case .delete: Text("This deletes from your account and your iPhone. You can undo it (⌘Z), and a copy is kept in the backups folder. Neither includes the notes field.")
            case .deleteGroup: Text("The group is deleted from all your devices. The contacts in it stay.")
            case .removeCompany(let c):
                Text("The company is removed from \(c.count) cards, and all contacts stay. A card with no name other than the company keeps it as its name.")
            case .repairAll(let kind, let people):
                let samples = people.prefix(3).flatMap { Doctor.preview(kind, $0) }.prefix(4)
                    .map { "\u{2068}\($0.before)\u{2069} \(AppLanguage.arrow) \($0.after.isEmpty ? tr("The repeated one goes") : "\u{2068}\($0.after)\u{2069}")" }
                Text(tr("Examples:") + "\n" + samples.joined(separator: "\n") + "\n\n" + tr("A backup is kept before the repair."))
            case .detach(let issue, let owner):
                Text("\u{2068}\(issue.shownValue)\u{2069} is removed from: \(issue.people.filter { $0.id != owner.id }.map(\.name).joined(separator: tr(", "))). All cards stay, and a backup is kept.")
            case .removeValue(let issue):
                let card = issue.people[0].card
                let left = (card.phoneNumbers.map(\.value.stringValue) + card.emailAddresses.map { $0.value as String })
                    .filter { $0 != issue.value }.map { "\u{2068}\($0)\u{2069}" }
                Text(tr("\u{2068}\(issue.value)\u{2069} is deleted from “\(issue.people[0].name)” and the card stays.")
                     + "\n" + (left.isEmpty ? tr("Note: the card will have no number and no email.") : tr("It keeps: \(left.joined(separator: tr(", ")))")))
            case .callerPosters:
                Text("Company, job title, department, groups and more are written on the poster of each card, with its current poster picture behind the text. A card with nothing else on it does not change. A large number may take a few minutes.")
            case .unify(let people):
                Text("Saudi numbers that begin with 05 change to \u{200E}+9665 on \(book.numbersToUnify(people).count) cards. Other numbers are not affected.")
            }
        }
    }
}
