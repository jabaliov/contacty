import Contacts
import SwiftUI

/// Chooses which cards to merge, which one stays and what it is called. Used for duplicates and for any selection.
struct MergeView: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.dismiss) private var dismiss
    let people: [Person]
    let reason: String
    let inSheet: Bool
    var issue: Issue?
    @State private var primary: String?
    @State private var excluded = Set<String>()
    @State private var name = PersonName(given: "")
    @State private var started = false

    private var included: [Person] { people.filter { !excluded.contains($0.id) } }
    private var keep: Person? { included.first { $0.id == primary } ?? included.max { $0.richness < $1.richness } }

    private static func name(of p: Person) -> PersonName {
        let n = PersonName(p.card)
        // A card without a personal name is known by its company or number.
        return n.isEmpty ? PersonName(given: p.name) : n
    }
    private var names: [PersonName] {
        var seen = Set<String>()
        return included.map(Self.name).filter { seen.insert($0.full).inserted }
    }
    /// Groups of other accounts cannot hold the kept card.
    private var strandedGroups: [String] {
        guard let keep else { return [] }
        return Set(included.flatMap(\.groupIDs)).compactMap(book.data.group).filter { $0.accountID != keep.accountID }.map(\.name).sorted()
    }

    var body: some View {
        Form {
            Section {
                ForEach(people) { row($0) }
            } header: { Text(reason) } footer: { Text("Uncheck any card that belongs to someone else.") }

            Section {
                Picker("Choose the Name", selection: $name) {
                    ForEach(names, id: \.self) { Text($0.full).tag($0) }
                    if !names.contains(name) { Text(name.full.isEmpty ? tr("Typed name") : name.full).tag(name) }
                }.pickerStyle(.radioGroup)
                TextField("First Name", text: $name.given)
                TextField("Middle Name", text: $name.middle)
                TextField("Last Name", text: $name.family)
            } header: { Text("Name after Merging") } footer: { Text("Choose a name or edit it. The other names are kept on the card as “Other name”.") }

            Section {
                if !inSheet {
                    Button(action: merge) {
                        if book.busy { ProgressView().controlSize(.small) } else { Text("Merge \(included.count) Cards") }
                    }
                    .buttonStyle(.glassProminent).controlSize(.large).disabled(!ready).frame(maxWidth: .infinity)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("All numbers, addresses, notes and groups move to the card that stays. The other cards are deleted only after everything has arrived. If the photos differ, the photo of the card that stays is kept and the others go to the backups.")
                    if !strandedGroups.isEmpty {
                        Text("These groups do not move, because they are in another account: \(strandedGroups.joined(separator: tr(", ")))").foregroundStyle(.orange)
                    }
                }
            }
            if let issue {
                Section("Or: the cards are for different people") {
                    if issue.kind != .sameName {
                        ForEach(issue.people) { p in
                            LabeledContent {
                                Button("Theirs Alone") { screen.question = .detach(issue, p) }
                            } label: { Text("\u{2068}\(issue.shownValue)\u{2069} belongs to \u{2068}\(p.name)\u{2069}") }
                        }
                    }
                    LabeledContent(issue.kind == .sameName ? tr("Only the Names Are Alike") : tr("They Really Share It")) { Button("Ignore") { book.ignore(issue) } }
                }
            }
        }
        .formStyle(.grouped)
        .disabled(book.busy)
        .onAppear { if !started { started = true; suggestName() } }
        .toolbar {
            if inSheet {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Merge", action: merge).keyboardShortcut(.defaultAction).disabled(!ready) }
            }
        }
    }

    private var ready: Bool { included.count > 1 && !name.isEmpty && !book.busy }

    private func suggestName() {
        let named = included.filter { !PersonName($0.card).isEmpty }
        if let best = named.first(where: { $0.id == keep?.id }) ?? named.first ?? keep { name = Self.name(of: best) }
    }

    private func merge() {
        guard ready, let keep else { return }
        let chosen = included, name = name
        if inSheet { dismiss() }
        Task {
            if await book.merge(chosen, into: keep, name: name) {
                if screen.scope != .issues { screen.selection = [keep.id] }
            }
        }
    }

    private func row(_ p: Person) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("Include \(p.name)", isOn: Binding { !excluded.contains(p.id) } set: { on in
                if on { excluded.remove(p.id) } else { excluded.insert(p.id) }
                if !names.contains(name) { suggestName() }
            }).labelsHidden().toggleStyle(.checkbox).padding(.top, 14)
            Avatar(person: p, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(p.name).font(.headline)
                ForEach(p.card.phoneNumbers, id: \.identifier) { Text("\u{2066}\($0.value.stringValue)\u{2069}") }
                ForEach(p.card.emailAddresses, id: \.identifier) { Text($0.value as String) }
                Text([p.organization, book.data.account(p.accountID)?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if keep?.id == p.id { Label("Stays", systemImage: "checkmark.circle.fill").foregroundStyle(.tint) }
            else if !excluded.contains(p.id) { Button("Keep This One") { primary = p.id } }
        }.padding(.vertical, 4)
    }
}
