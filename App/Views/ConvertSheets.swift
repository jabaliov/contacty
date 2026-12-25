import SwiftUI

/// Everyone with an address at a domain gets the company behind it.
struct EmailCompanySheet: View {
    @Environment(Book.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State var chosen: Set<String> = []
    @State private var company = ""
    @State private var query = ""
    @State private var keepOthers = false
    @State private var done: String?

    private var clean: String { company.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let domains = book.data.emailDomains, people = book.data.people(domains: chosen)
        let shown = query.isEmpty ? domains : domains.filter { $0.id.contains(Mail.clean(query)) }
        let plan = Assignment(.company, clean, people), targets = clean.isEmpty ? [] : plan.targets(keepOthers: keepOthers)
        VStack(spacing: 0) {
            HStack {
                Text("Email Endings").font(.headline)
                Spacer()
                TextField("Search", text: $query, prompt: Text("Search \(domains.count) endings")).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Table(shown, selection: $chosen) {
                TableColumn(tr("Ending")) { Text("\u{2066}\($0.name)\u{2069}").lineLimit(1) }
                TableColumn(tr("Cards")) { Text("\($0.count)").monospacedDigit().foregroundStyle(.secondary) }.width(70)
            }
            .overlay { if shown.isEmpty { ContentUnavailableView(query.isEmpty ? tr("No Emails on Your Cards") : tr("No Results"), systemImage: "envelope") } }
            Form {
                Section {
                    if chosen.isEmpty {
                        Text("Choose one ending or more, then the company it belongs to.").foregroundStyle(.secondary)
                    } else {
                        SuggestField(title: tr("Company"), text: $company, suggestions: book.companies, prompt: tr("Choose a company or type a new one"),
                                     nearby: book.dataCompanies(people), nearbyTitle: tr("Companies with This Email"))
                        if !chosen.isDisjoint(with: Mail.open) {
                            Label("Your choice includes a public email service that anyone can use, so it does not tell where someone works.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        if !clean.isEmpty { OthersRows(plan: plan, keepOthers: $keepOthers) }
                    }
                    if let done { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                } footer: { Text("The cards are backed up before any change.") }
            }
            .formStyle(.grouped).frame(height: chosen.isEmpty ? 110 : 240)
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 640, idealHeight: 700)
        .disabled(book.busy)
        .onChange(of: chosen) { done = nil; if clean.isEmpty { company = "" } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(targets.isEmpty ? tr("Set Company") : tr("Set Company for \(targets.count)")) {
                    Task {
                        guard await book.bulkEdit(targets, [.company: clean]) else { return }
                        done = tr("The company is now “\(clean)” on \(targets.count) cards.")
                    }
                }.keyboardShortcut(.defaultAction).disabled(targets.isEmpty || book.busy)
            }
        }
    }
}

extension Book {
    /// Companies already written on these cards.
    func dataCompanies(_ people: [Person]) -> [Company] { Snapshot(people: people).companies }
}

/// What an assignment would change, and the choice to leave other values alone.
struct OthersRows: View {
    let plan: Assignment
    @Binding var keepOthers: Bool
    var body: some View {
        LabeledContent("\(plan.field.title) is empty") { Text("\(plan.empty.count) cards").monospacedDigit() }
        if !plan.same.isEmpty { LabeledContent("Already have this value") { Text("\(plan.same.count) cards").monospacedDigit() } }
        if !plan.other.isEmpty {
            Toggle(isOn: Binding { !keepOthers } set: { keepOthers = !$0 }) {
                Text("Replace the different values on \(plan.other.count) cards")
                Text(plan.replaced.prefix(4).map { "\($0.name) (\($0.count))" }.joined(separator: tr(", ")) + (plan.replaced.count > 4 ? tr(" and more") : ""))
            }
        }
    }
}

/// Changes how numbers begin, such as 05 to +966.
struct PhonePrefixSheet: View {
    @Environment(Book.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State var chosen: Set<String> = []
    @State private var typed = ""
    @State private var new = "+966"
    @State private var done: String?

    var body: some View {
        let beginnings = book.data.phoneBeginnings
        let extra = PhonePrefix.compact(typed) ?? "", to = PhonePrefix.compact(new) ?? ""
        let from = Array(chosen) + (extra.isEmpty ? [] : [extra])
        let plan = PhonePrefix.plan(book.data.people, from: from, to: to)
        VStack(spacing: 0) {
            Table(beginnings, selection: $chosen) {
                TableColumn(tr("Number Beginning")) { Text("\u{2066}\($0.name)\u{2069}").monospacedDigit() }
                TableColumn(tr("Country")) { b in
                    Text(b.name.hasPrefix("+") ? PhoneCode.name(String(b.name.dropFirst())) ?? "" : "").foregroundStyle(.secondary)
                }
                TableColumn(tr("Cards")) { Text("\($0.count)").monospacedDigit().foregroundStyle(.secondary) }.width(70)
            }
            .overlay { if beginnings.isEmpty { ContentUnavailableView("No Phone Numbers", systemImage: "phone") } }
            Form {
                Section {
                    TextField("Another Beginning", text: $typed, prompt: Text("Example: 0555"))
                    // The mark keeps the plus sign on the left in Arabic.
                    TextField("Replace With", text: Binding { "\u{200E}" + new } set: { new = $0.replacingOccurrences(of: "\u{200E}", with: "") }, prompt: Text("Example: \u{2066}+966\u{2069}"))
                    if from.isEmpty {
                        Text("Choose the beginnings to change from the table.").foregroundStyle(.secondary)
                    } else if !to.isEmpty {
                        LabeledContent("Will Change") { Text("\(plan.numbers) numbers on \(plan.people.count) cards").monospacedDigit() }
                        ForEach(Array(plan.samples.enumerated()), id: \.offset) { _, s in
                            LabeledContent("\u{2066}\(s.before)\u{2069}") { Text("\u{2066}\(s.after)\u{2069}") }.monospacedDigit().foregroundStyle(.secondary)
                        }
                        if !plan.wrong.isEmpty {
                            Label("\(plan.wrong.count) numbers left as is, because the length would be wrong, such as \u{2066}\(plan.wrong[0])\u{2069}", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                    if let done { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                } footer: { Text("When a country code is put in, only the first zero goes: \u{200E}05 becomes \u{200E}+9665. A backup is kept before any change.") }
            }
            .formStyle(.grouped).frame(height: from.isEmpty ? 200 : 320)
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 640, idealHeight: 700)
        .disabled(book.busy)
        .onChange(of: chosen) { if !chosen.isEmpty { done = nil } }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(plan.numbers == 0 ? tr("Replace") : tr("Replace \(plan.numbers)")) {
                    Task {
                        guard let count = await book.replacePrefixes(from, with: to, of: book.data.people) else { return }
                        chosen = []; typed = ""
                        done = tr("Changed \(count) numbers to \u{2066}\(to)\u{2069}.")
                    }
                }.keyboardShortcut(.defaultAction).disabled(plan.numbers == 0 || book.busy)
            }
        }
    }
}

/// Gives everyone in a group a value in one field, then keeps or deletes the group.
struct GroupFieldSheet: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.dismiss) private var dismiss
    let group: GroupInfo
    @State var field: ValueField
    @State private var value = ""
    @State private var keepOthers = false
    @State private var deleting = false
    static let fields: [ValueField] = [.company, .department, .job, .city, .region, .country, .prefix, .suffix]

    var body: some View {
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let people = book.data.people(in: .group(group.id)), plan = Assignment(field, clean, people)
        Form {
            Section("Convert the Group “\(group.name)”") {
                Picker("To", selection: $field) { ForEach(Self.fields) { Text($0.title).tag($0) } }
                SuggestField(title: tr("Value"), text: $value, suggestions: book.data.values(field))
                if !clean.isEmpty { OthersRows(plan: plan, keepOthers: $keepOthers) }
            }
            Section {
                Picker("After Converting, the Group", selection: $deleting) {
                    Text("Stays as it is").tag(false)
                    Text("Is deleted, the group only").tag(true)
                }.pickerStyle(.radioGroup)
            } footer: {
                Text(deleting && keepOthers && !plan.other.isEmpty
                     ? tr("All contacts stay, but \(plan.other.count) of them will not get the new value, so nothing will show that they were in the group.")
                     : tr("All contacts stay either way. A backup is kept before the change."))
            }
        }
        .formStyle(.grouped).frame(width: 500).fixedSize(horizontal: false, vertical: true)
        .disabled(book.busy)
        .onAppear { value = group.name }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(deleting ? tr("Convert and Delete Group") : tr("Convert")) {
                    Task {
                        guard await book.turn(group, into: field, clean, keepOthers: keepOthers, deleting: deleting) else { return }
                        if deleting, screen.scope == .group(group.id) { screen.scope = .all }
                        dismiss()
                    }
                }.keyboardShortcut(.defaultAction).disabled(clean.isEmpty || people.isEmpty || book.busy)
            }
        }
    }
}

/// Makes the group at one press and shows it.
struct MakeGroupButton: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    let name: String
    let people: () -> [Person]
    var body: some View {
        Button("Convert to Group", systemImage: "folder.badge.plus") {
            Task { if let g = await book.makeGroup(name, with: people()).first { screen.scope = .group(g.id) } }
        }
    }
}
