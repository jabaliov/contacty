import Contacts
import SwiftUI
import UniformTypeIdentifiers

/// How the app was started.
enum Launch {
    /// `--demo` shows made-up contacts and never touches the real ones.
    static let demo = CommandLine.arguments.contains("--demo")
    static let testing = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    static func value(_ key: String) -> String? {
        let all = CommandLine.arguments
        return all.firstIndex(of: key).flatMap { all.indices.contains($0 + 1) ? all[$0 + 1] : nil }
    }
}

/// Quitting waits for edits that are still being saved, or not yet saved.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var beforeQuit: (() async -> Void)?
    #if DEBUG
    func applicationDidFinishLaunching(_ notification: Notification) { Task { await WindowPictures.run() } }
    #endif
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let work = Self.beforeQuit else { return .terminateNow }
        Task { @MainActor in
            await work()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

@main struct ContactyApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var book: Book
    @State private var remote: Remote
    @State private var screen = Screen()
    @State private var updates = Updates()

    init() {
        // Otherwise AppKit takes words such as the name after --open for files, and shows no window.
        UserDefaults.standard.register(defaults: ["NSTreatUnknownArgumentsAsOpen": "NO"])
        // AppKit mirrors the window buttons and toolbar only when these are saved before the first window.
        for key in ["AppleTextDirection", "NSForceRightToLeftWritingDirection"] {
            if AppLanguage.isArabic { UserDefaults.standard.set(true, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        let book = Self.makeBook()
        _book = State(initialValue: book)
        _remote = State(initialValue: Remote(book))
    }

    private static func makeBook() -> Book {
        guard Launch.demo || Launch.testing else { return Book(SystemBackend()) }
        let defaults = UserDefaults(suiteName: "demo")!
        defaults.removePersistentDomain(forName: "demo")
        return Book(DemoBackend(), backupFolder: FileManager.default.temporaryDirectory.appending(path: "Backups"), defaults: defaults)
    }

    var body: some Scene {
        Window("Contacty", id: "main") {
            RootView()
                .modifier(Shared(book: book, screen: screen, remote: remote, updates: updates))
                .frame(minWidth: 960, minHeight: 560)
                .task {
                    remote.start()
                    AppDelegate.beforeQuit = { [book, screen] in await screen.finishSaving(book) }
                }
                .task { await updates.checkDaily() }
        }
        .defaultSize(width: 1220, height: 780).defaultLaunchBehavior(.presented)
        .commands { AppCommands(book: book, screen: screen, updates: updates) }

        Window("Contacty Help", id: "help") {
            HelpView().modifier(Shared(book: book, screen: screen, remote: remote, updates: updates))
        }
        .defaultSize(width: 760, height: 560)
        .defaultLaunchBehavior(.suppressed).restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            SettingsView().modifier(Shared(book: book, screen: screen, remote: remote, updates: updates))
        }
    }

    /// Everything a window needs, whichever one it is.
    private struct Shared: ViewModifier {
        let book: Book, screen: Screen, remote: Remote, updates: Updates
        func body(content: Content) -> some View {
            content.environment(book).environment(screen).environment(remote).environment(updates).appLanguage()
        }
    }
}

/// The standard About panel, with who made the app.
@MainActor enum About {
    static func show() {
        let center = NSMutableParagraphStyle(); center.alignment = .center
        let base: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize), .foregroundColor: NSColor.labelColor, .paragraphStyle: center]
        func link(_ text: String, _ url: URL) -> NSAttributedString { NSAttributedString(string: text, attributes: base.merging([.link: url]) { $1 }) }
        let text = NSMutableAttributedString(string: tr("Made by") + " ", attributes: base)
        text.append(link("Mohammed Jabali", Updates.developer))
        text.append(NSAttributedString(string: "\n" + tr("Free and open source on") + " ", attributes: base))
        text.append(link("GitHub", Updates.project))
        NSApp.activate()
        NSApp.orderFrontStandardAboutPanel(options: [.credits: text])
    }
}

enum Sheet: Identifiable {
    case newCard, edit(Person), newGroup([Person]), renameGroup(GroupInfo), renameCompany(Company), setCompany([Person]), setPrefix([Person]), bulk([Person]), merge([Person]), values(ValueField, String?)
    case emailCompany, phonePrefix, groupField(GroupInfo, ValueField)
    var id: String {
        switch self {
        case .newCard: "new"
        case .edit(let p): "edit" + p.id
        case .newGroup: "group"
        case .renameGroup(let g): "rename" + g.id
        case .renameCompany(let c): "company" + c.id
        case .setCompany: "setCompany"
        case .setPrefix: "setPrefix"
        case .bulk: "bulk"
        case .values: "values"
        case .merge: "merge"
        case .emailCompany: "emailCompany"
        case .phonePrefix: "phonePrefix"
        case .groupField(let g, _): "groupField" + g.id
        }
    }
}

enum Question {
    case delete([Person]), deleteGroup(GroupInfo), removeCompany(Company), unify([Person]), repairAll(IssueKind, [Person]), detach(Issue, Person), removeValue(Issue), callerPosters([Person])
}

/// What the window is showing.
@MainActor @Observable final class Screen {
    var scope: Scope? = .all { didSet { if scope != oldValue { selection = []; issueID = nil } } }
    var selection = Set<String>()
    var issueID: String?
    var issueKind: IssueKind?
    var query = ""
    var conditions = Set<Condition>()
    var facets: [Facet: String] = [:]
    var prefix: String? {
        get { facets[.field(.prefix)] }
        set { facets[.field(.prefix)] = newValue }
    }
    var filtering: Bool { !conditions.isEmpty || !facets.isEmpty }
    func clearFilters() { conditions = []; facets = [:] }
    /// Sample-data checks only.
    var typed: String?
    /// When on, the chosen card opens ready to edit.
    var editing = UserDefaults.standard.bool(forKey: "editing") { didSet { UserDefaults.standard.set(editing, forKey: "editing") } }
    /// Edits not yet saved in the card form. They are saved when the card is left, or the app quits.
    @ObservationIgnored var unsaved: (draft: Draft, id: String)?
    @ObservationIgnored private var saving: Task<Void, Never>?

    func saveUnsaved(_ book: Book) {
        guard let (draft, id) = unsaved else { return }
        unsaved = nil
        let before = saving
        saving = Task {
            _ = await before?.value
            // Group changes are measured against the card as it is now.
            guard let person = book.data.people.first(where: { $0.id == id }) else { return }
            _ = await book.save(draft, editing: person)
        }
    }
    func finishSaving(_ book: Book) async {
        saveUnsaved(book)
        await saving?.value
    }
    var sort = SortKey.given
    var descending = false
    var sheet: Sheet?
    var question: Question?
    var importing = false
    var searching = false
    var settingsTab = SettingsTab.general
    var helpTopic: HelpTopic? = .start

    private struct Key: Equatable {
        let version: Int, scope: Scope, query: String, conditions: Set<Condition>, sort: SortKey, descending: Bool, facets: [Facet: String]
    }
    @ObservationIgnored private var cache: (key: Key, people: [Person])?

    /// Sorting thousands of names on every click would be slow, so the last result is kept.
    func people(_ book: Book) -> [Person] {
        let key = Key(version: book.version, scope: scope ?? .all, query: query, conditions: conditions, sort: sort, descending: descending, facets: facets)
        if let cache, cache.key == key { return cache.people }
        let people = book.data.people(in: key.scope, query: query, conditions: conditions, sort: sort, descending: descending, facets: facets)
        cache = (key, people)
        return people
    }

    func export(_ people: [Person], _ book: Book, csv: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [csv ? .commaSeparatedText : .vCard]
        panel.nameFieldStringValue = people.count == 1 ? people[0].name.replacingOccurrences(of: "/", with: "-") : tr("Contacts")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = csv ? Data(CSV.make(people, book.data).utf8) : try book.vCard(people)
            try data.write(to: url, options: .atomic)
        } catch { book.message = tr("Could not export: \(error.localizedDescription)") }
    }
}

struct AppCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    let book: Book
    let screen: Screen
    let updates: Updates
    private var ready: Bool { book.access == .granted && book.loaded && screen.sheet == nil }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Contacty") { About.show() }
            CheckForUpdates(updates: updates, screen: screen)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Contact", systemImage: "person.badge.plus") { screen.sheet = .newCard }
                .keyboardShortcut("n").disabled(!ready)
            Button("New Group", systemImage: "folder.badge.plus") { screen.sheet = .newGroup([]) }
                .keyboardShortcut("n", modifiers: [.command, .shift]).disabled(!ready)
            Divider()
            Button("Import Cards…", systemImage: "square.and.arrow.down") { screen.importing = true }
                .keyboardShortcut("i").disabled(!ready)
            Menu("Export Shown List", systemImage: "square.and.arrow.up") {
                Button("vCard Cards…") { screen.export(screen.people(book), book, csv: false) }
                Button("CSV Table…") { screen.export(screen.people(book), book, csv: true) }
            }.disabled(!ready)
            Divider()
            Button("Unify Values…", systemImage: "character.cursor.ibeam") { screen.sheet = .values(.prefix, nil) }
                .keyboardShortcut("u", modifiers: [.command, .shift]).disabled(!ready)
            Button("Company from Email…", systemImage: "envelope.badge") { screen.sheet = .emailCompany }.disabled(!ready)
            Button("Phone Number Beginnings…", systemImage: "phone.badge.checkmark") { screen.sheet = .phonePrefix }.disabled(!ready)
            Button("Show Backups", systemImage: "clock.arrow.circlepath") { book.showBackups() }
        }
        CommandGroup(replacing: .undoRedo) {
            // Always on: while typing, they belong to the text.
            Button(book.nextUndo.map { tr("Undo \($0.title)") } ?? tr("Undo"), systemImage: "arrow.uturn.backward") { Travel.go(back: true, book, screen) }
                .keyboardShortcut("z")
            Button(book.nextRedo.map { tr("Redo \($0.title)") } ?? tr("Redo"), systemImage: "arrow.uturn.forward") { Travel.go(back: false, book, screen) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(after: .textEditing) {
            Button("Search Contacts", systemImage: "magnifyingglass") { screen.searching = true }
                .keyboardShortcut("f").disabled(!ready)
        }
        CommandGroup(after: .toolbar) {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await book.start() } }.keyboardShortcut("r")
        }
        CommandGroup(replacing: .help) {
            Button("Contacty Help", systemImage: "questionmark.circle") { openWindow(id: "help") }.keyboardShortcut("?")
            Divider()
            Link("Report a Problem", destination: Updates.issues)
            Link("Contacty on GitHub", destination: Updates.project)
        }
    }
}

/// Undo and Redo. While a text field has typing of its own to take back, that comes first, as in any app.
@MainActor enum Travel {
    static func go(back: Bool, _ book: Book, _ screen: Screen) {
        if let text = NSApp.keyWindow?.firstResponder as? NSText, let manager = text.undoManager, back ? manager.canUndo : manager.canRedo {
            back ? manager.undo() : manager.redo()
        } else { cards(back: back, book, screen) }
    }
    static func cards(back: Bool, _ book: Book, _ screen: Screen) {
        guard book.access == .granted, book.loaded, !book.busy, screen.sheet == nil else { NSSound.beep(); return }
        Task {
            // Typing that was not saved yet is the last change.
            await screen.finishSaving(book)
            if back ? book.nextUndo == nil : book.nextRedo == nil { NSSound.beep() } else { await book.travel(back: back) }
        }
    }
}

/// In the toolbar, so taking a change back is always in sight.
struct UndoButton: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    var body: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") { Travel.cards(back: true, book, screen) }
            .disabled(book.nextUndo == nil || book.busy)
            .help(book.nextUndo.map { tr("Undo \($0.title) (⌘Z)") } ?? tr("Nothing to undo"))
    }
}

/// Opens Settings, where the answer shows.
private struct CheckForUpdates: View {
    @Environment(\.openSettings) private var openSettings
    let updates: Updates
    let screen: Screen
    var body: some View {
        Button("Check for Updates…") {
            screen.settingsTab = .general
            openSettings()
            Task { await updates.check() }
        }
    }
}
