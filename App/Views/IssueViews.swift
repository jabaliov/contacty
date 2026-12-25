import Contacts
import SwiftUI

extension Issue {
    /// Shared numbers are matched by their last digits; show one as it is written on a card.
    var shownValue: String {
        guard kind == .samePhone else { return value }
        return people.lazy.flatMap(\.card.phoneNumbers).map(\.value.stringValue)
            .first { Normalize.phoneTail(Normalize.digits($0)) == value } ?? value
    }
}

struct IssueList: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen

    var body: some View {
        @Bindable var screen = screen
        let all = book.issues
        let shown = all.filter { screen.issueKind == nil || $0.kind == screen.issueKind }
        let groups = Dictionary(grouping: shown, by: \.kind)
        List(selection: $screen.issueID) {
            ForEach(IssueKind.allCases.filter { groups[$0] != nil }) { kind in
                Section("\(kind.title) (\(groups[kind]!.count))") {
                    ForEach(groups[kind]!) { issue in
                        HStack(spacing: 10) {
                            Avatar(person: issue.people[0], size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(issue.people[0].name).font(.body.weight(.medium)).lineLimit(1)
                                Text(note(issue)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        .padding(.vertical, 3).tag(issue.id)
                        .contextMenu { Button("Ignore", systemImage: "eye.slash") { book.ignore(issue) } }
                    }
                }
            }
        }
        // Once a case is solved the next one opens by itself.
        .onChange(of: shown.map(\.id)) { old, new in
            guard let id = screen.issueID, !new.contains(id) else { return }
            let place = old.firstIndex(of: id) ?? 0
            let left = Set(new)
            screen.issueID = old.dropFirst(place).first { left.contains($0) } ?? new.last
        }
        .overlay {
            if !book.loaded { ProgressView() }
            else if shown.isEmpty { ContentUnavailableView("No Issues", systemImage: "checkmark.circle", description: Text("Your contacts are in good shape.")) }
        }
        .navigationTitle("Issues").navigationSubtitle(tr("\(shown.count) issues"))
        .toolbar {
            ToolbarItem {
                Menu {
                    Picker("Kind of Issue", selection: $screen.issueKind) {
                        Text("All Issues").tag(IssueKind?.none)
                        ForEach(IssueKind.allCases.filter { k in all.contains { $0.kind == k } }) { Text($0.title).tag(Optional($0)) }
                    }.pickerStyle(.inline)
                    if book.ignoredCount > 0 { Button("Show Ignored (\(book.ignoredCount))") { book.restoreIgnored() } }
                } label: {
                    Label("Kind of Issue", systemImage: screen.issueKind == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }.menuIndicator(.hidden).help("Kind of Issue")
            }
        }
    }

    private func note(_ issue: Issue) -> String {
        if issue.kind.isShared { return tr("\(issue.people.count) cards") + " · \u{2068}\(issue.kind == .sameName ? issue.people[0].name : issue.shownValue)\u{2069}" }
        if !issue.value.isEmpty { return "\u{2068}\(issue.value)\u{2069}" }
        return Doctor.preview(issue.kind, issue.people[0]).first.map { "\u{2068}\($0.before)\u{2069}" } ?? issue.people[0].subtitle
    }
}

struct IssueDetail: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    let issue: Issue
    @State private var name = ""
    private var person: Person { issue.people[0] }

    var body: some View {
        if issue.kind.isShared {
            MergeView(people: issue.people, reason: issue.kind.title, inSheet: false, issue: issue)
        } else {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Avatar(person: person, size: 52)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(person.name).font(.title2.bold())
                            ForEach(person.card.phoneNumbers, id: \.identifier) { Text("\u{2066}\($0.value.stringValue)\u{2069}") }
                            ForEach(person.card.emailAddresses, id: \.identifier) { Text($0.value as String) }
                            if !person.organization.isEmpty { Text(person.organization).foregroundStyle(.secondary) }
                        }.textSelection(.enabled)
                    }.padding(.vertical, 4)
                }
                Section {
                    if issue.kind == .badPhone, let problem = Doctor.phoneProblem(issue.value) {
                        LabeledContent("\u{2066}\(issue.value)\u{2069}") { Text(problem).foregroundStyle(.orange) }
                    }
                    if issue.kind == .badEmail, !Doctor.canRepair(issue) {
                        LabeledContent("Email") { Text(issue.value).foregroundStyle(.orange) }
                    }
                    if Doctor.canRepair(issue) {
                        ForEach(Array(Doctor.preview(issue.kind, person).enumerated()), id: \.offset) { _, change in
                            LabeledContent {
                                if change.after.isEmpty { Text("The repeated one goes").foregroundStyle(.secondary) }
                                else { Text("\u{2068}\(change.after)\u{2069}").foregroundStyle(.green) }
                            } label: { Text("\u{2068}\(change.before)\u{2069}").strikethrough() }
                        }
                    }
                } header: { Label(issue.kind.title, systemImage: issue.kind.icon) } footer: { Text(issue.kind.advice) }

                Section("Solution") { solutions }
            }
            .formStyle(.grouped).disabled(book.busy)
        }
    }

    @ViewBuilder private var solutions: some View {
        if Doctor.canRepair(issue) {
            Button("Repair") { Task { await book.repair(issue.kind, [person]) } }.buttonStyle(.glassProminent).controlSize(.large)
            let same = book.issues.filter { $0.kind == issue.kind }.flatMap(\.people)
            if issue.kind.isSafe, same.count > 1 {
                Button("Repair All Similar Issues (\(same.count))…") { screen.question = .repairAll(issue.kind, same) }
            }
        }
        switch issue.kind {
        case .nameInCompany:
            Button("This is a person: move it to the name") { Task { await book.setCompany("", for: [person]) } }
            Button("This really is a company: leave it as it is") { Task { await book.markAsCompany(person) } }
        case .noName:
            TextField("Name", text: $name).onSubmit(saveName)
            Button("Save Name", action: saveName).disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
        default: EmptyView()
        }
        if issue.kind == .badPhone || issue.kind == .badEmail {
            Button(issue.kind == .badPhone ? tr("Delete This Number Only…") : tr("Delete This Email Only…"), role: .destructive) { screen.question = .removeValue(issue) }
        }
        Button("Open the Card to Edit…") { screen.sheet = .edit(person) }
        if issue.kind == .unreachable || issue.kind == .noName {
            Button("Delete Card…", role: .destructive) { screen.question = .delete([person]) }
        }
        Button("Ignore: Not an Issue") { book.ignore(issue) }
    }

    private func saveName() {
        let clean = Doctor.collapse(name)
        guard !clean.isEmpty, !book.busy else { return }
        Task { await book.setName(clean, for: person) }
    }
}
