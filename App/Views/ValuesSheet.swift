import SwiftUI

/// Changes or removes one value of a field on every card that holds it, such as «دكتور» → «د.».
struct ValuesSheet: View {
    @Environment(Book.self) private var book
    @Environment(\.dismiss) private var dismiss
    @State var field: ValueField
    @State var chosen: String?
    @State private var text = ""
    @State private var query = ""
    @State private var removing = false
    @State private var done: String?

    private var values: [Company] { book.data.values(field) }
    private var picked: Company? { values.first { $0.id == chosen } }
    private var clean: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { picked != nil && !clean.isEmpty && clean != picked?.name && !book.busy }

    var body: some View {
        let shown = query.isEmpty ? values : values.filter { $0.id.contains(field.key(query)) }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // Six fields are too many for a segmented control; a pop-up menu holds them all.
                Picker("Field", selection: $field) { ForEach(ValueField.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.menu).fixedSize()
                Spacer()
                TextField("Search", text: $query, prompt: Text("Search \(values.count) values"))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 240)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)

            Table(shown, selection: $chosen) {
                TableColumn(tr("Value")) { Text($0.name).lineLimit(1) }
                TableColumn(tr("Cards")) { Text("\($0.count)").monospacedDigit().foregroundStyle(.secondary) }.width(70)
            }
            .overlay {
                if shown.isEmpty {
                    ContentUnavailableView(query.isEmpty ? tr("No Values in \(field.title)") : tr("No Results"), systemImage: "character.cursor.ibeam")
                }
            }

            Form {
                Section {
                    if let picked {
                        LabeledContent("Current Value") { Text(picked.name) }
                        LabeledContent("On") { Text("\(picked.count) cards").monospacedDigit() }
                        TextField("New Value", text: $text)
                        let other = field.key(clean)
                        if !clean.isEmpty, other != picked.id, let joined = values.first(where: { $0.id == other }) {
                            Label("“\(joined.name)” is already on \(joined.count) cards, so the two become one value.", systemImage: "arrow.triangle.merge")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("Choose a value from the table to change it on every card that has it.").foregroundStyle(.secondary)
                    }
                    if let done { Label(done, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                } footer: { Text("The cards are backed up before any change.") }
            }
            .formStyle(.grouped).scrollDisabled(true).frame(height: picked == nil ? 110 : 190)
        }
        .frame(minWidth: 560, idealWidth: 600, minHeight: 620, idealHeight: 680)
        .disabled(book.busy)
        .onSubmit(apply)
        .onChange(of: field) { chosen = nil; query = ""; done = nil }
        .onChange(of: picked?.name, initial: true) { text = picked?.name ?? "" }
        .confirmationDialog(tr("Remove “\(picked?.name ?? "")” from \(picked?.count ?? 0) cards?"), isPresented: $removing) {
            Button("Remove", role: .destructive) { run("") }
        } message: { Text("\(field.title) is cleared from these cards. The cards themselves stay.") }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .destructiveAction) { Button("Remove from Cards…") { removing = true }.disabled(picked == nil || book.busy) }
            ToolbarItem(placement: .automatic) {
                Button("Convert to Group", action: group).disabled(picked == nil || book.busy).help("Creates a group with the same name and puts everyone who has the value in it")
            }
            ToolbarItem(placement: .confirmationAction) { Button("Change", action: apply).keyboardShortcut(.defaultAction).disabled(!ready) }
        }
    }

    private func group() {
        guard let picked else { return }
        Task {
            let groups = await book.makeGroup(picked.name, with: book.data.people(field, picked.id))
            if !groups.isEmpty { done = tr("\(picked.count) cards joined the group “\(groups[0].name)”.") }
        }
    }

    private func apply() { if ready { run(clean) } }

    private func run(_ new: String) {
        guard let picked else { return }
        Task {
            let count = await book.replace(field, picked.id, with: new)
            guard count > 0 else { return }
            done = new.isEmpty ? tr("“\(picked.name)” was removed from \(count) cards.") : tr("“\(picked.name)” was changed to “\(new)” on \(count) cards.")
            chosen = new.isEmpty ? nil : field.key(new)
        }
    }
}
