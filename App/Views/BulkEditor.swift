import SwiftUI

/// Changes the shared fields of many cards at once. A field left as it was is not touched.
struct BulkEditor: View {
    @Environment(Book.self) private var book
    @Environment(\.dismiss) private var dismiss
    let people: [Person]
    static let fields: [ValueField] = [.prefix, .suffix, .company, .department, .job, .city, .region, .country]
    @State private var text: [ValueField: String] = [:]
    @State private var cleared: Set<ValueField> = []
    @State private var saving = false

    /// The value every selected card shares, or nil when they differ.
    private func common(_ f: ValueField) -> String? {
        let all = Set(people.map { f.values($0.card).first ?? "" })
        return all.count == 1 ? all.first : nil
    }
    private var changes: [ValueField: String] {
        var out: [ValueField: String] = [:]
        for f in Self.fields {
            if cleared.contains(f) { out[f] = ""; continue }
            let t = (text[f] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, t != common(f) { out[f] = t }
        }
        return out
    }

    var body: some View {
        Form {
            Section {
                ForEach(Self.fields.prefix(5)) { row($0) }
            } header: { Text("Name and Work") }
            Section {
                ForEach(Self.fields.dropFirst(5)) { row($0) }
            } header: { Text("Address") } footer: {
                Text("City, state and country are written in the first address of the card, and a “home” address is added to a card without one. A field you leave alone stays as it is, and a backup is kept before saving.")
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 600)
        .navigationTitle(tr("Edit \(people.count) Cards"))
        .disabled(saving)
        .onAppear { for f in Self.fields { text[f] = common(f) ?? "" } }
        .onSubmit(save)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button(changes.isEmpty ? tr("Save") : tr("Save \(changes.count) Fields"), action: save)
                    .keyboardShortcut(.defaultAction).disabled(changes.isEmpty || saving)
            }
        }
    }

    @ViewBuilder private func row(_ f: ValueField) -> some View {
        let binding = Binding { text[f] ?? "" } set: { text[f] = $0; if !$0.isEmpty { cleared.remove(f) } }
        let mixed = common(f) == nil
        SuggestField(title: f.title, text: binding, suggestions: book.data.values(f),
                     prompt: cleared.contains(f) ? tr("Will be cleared from all") : mixed ? tr("Different values, kept as they are") : tr("Empty"),
                     clear: { text[f] = ""; cleared.insert(f) })
    }

    private func save() {
        let changes = changes
        guard !changes.isEmpty, !saving else { return }
        saving = true
        Task {
            await book.bulkEdit(people, changes)
            dismiss()
        }
    }
}
