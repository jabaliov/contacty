import SwiftUI

/// Short answers, each with a button that opens what it describes.
enum HelpTopic: String, CaseIterable, Identifiable {
    case start, many, issues, merge, companies, posters, tools, privacy, shortcuts, problems
    var id: Self { self }
    var title: LocalizedStringKey {
        switch self {
        case .start: "Get Started"
        case .many: "Edit Many Cards"
        case .issues: "Find and Fix Issues"
        case .merge: "Merge Cards"
        case .companies: "Groups and Companies"
        case .posters: "Contact Posters"
        case .tools: "AI and Command Line"
        case .privacy: "Privacy and Backups"
        case .shortcuts: "Keyboard Shortcuts"
        case .problems: "Solve a Problem"
        }
    }
    var symbol: String {
        switch self {
        case .start: "flag"
        case .many: "square.and.pencil"
        case .issues: "stethoscope"
        case .merge: "arrow.triangle.merge"
        case .companies: "building.2"
        case .posters: "person.crop.rectangle.stack"
        case .tools: "terminal"
        case .privacy: "hand.raised"
        case .shortcuts: "keyboard"
        case .problems: "wrench.and.screwdriver"
        }
    }
}

struct HelpView: View {
    @Environment(Book.self) private var book
    @Environment(Screen.self) private var screen
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var screen = screen
        let topic = screen.helpTopic ?? .start
        NavigationSplitView {
            List(HelpTopic.allCases, selection: $screen.helpTopic) { Label($0.title, systemImage: $0.symbol) }
                .navigationSplitViewColumnWidth(min: 200, ideal: 220)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(topic.title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    page(topic)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 480, alignment: .leading).padding(24).frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Contacty Help")
        }
        .frame(minWidth: 640, minHeight: 420)
    }

    @ViewBuilder private func page(_ topic: HelpTopic) -> some View {
        switch topic {
        case .start:
            Text("Contacty works on the same contacts as the Contacts app. What you change here changes on your iPhone too.")
            Text("**The sidebar** has your groups and companies. Choose one to see only its cards.")
            Text("**The search field** finds names, numbers, emails, companies and cities. It understands different spellings of Arabic letters, and numbers with or without the country code.")
            Text("**The filter button** above the list sorts and narrows it down, by country, city, job title and more.")
            Text("**Edit Mode** (⌘E) opens every card ready to edit. Changes are saved when you move to another card.")
            action("Search Contacts", "magnifyingglass") { screen.searching = true }
        case .many:
            Text("Select cards while holding ⌘ or ⇧, then choose **Edit Fields**. Only the fields you change are written.")
            Text("**Unify Values** lists every value of a field, such as job titles, with how many cards have it. Change one and it changes everywhere, so “Eng.” and “Engineer” become one.")
            Text("**Company from Email** sets the company of everyone whose email ends the same way.")
            Text("**Phone Number Beginnings** turns local numbers into international ones.")
            action("Unify Values…", "character.cursor.ibeam") { screen.sheet = .values(.prefix, nil) }
        case .issues:
            Text("**Issues** in the sidebar lists what looks wrong: the same number on two cards, a number with a missing digit, a misspelled email, a card without a name.")
            Text("Each issue comes with its solution. When a repair is safe, one click can do all the similar ones.")
            Text("If something is not an issue, choose **Ignore**. You can bring ignored ones back in Settings.")
            action("Show Issues", "stethoscope") { screen.scope = .issues }
        case .merge:
            Text("Select the cards, then choose **Merge into One Card**. Pick the card that stays and the name.")
            Text("Every number, email, address, note and group moves to the card that stays. Different values are kept side by side. The other cards are deleted only after everything has arrived.")
            Text("If the photos differ, the card that stays keeps its own and the others go to the backups.")
        case .companies:
            Text("Drag cards from the list to a group, a company, a department or a job title in the sidebar.")
            Text("Control-click a group and choose **Convert To** to turn it into a company, a city or another field. Control-click a company to make a group of it.")
            Text("A group belongs to one account and takes only cards of that account.")
        case .posters:
            Text("A **contact poster** fills the iPhone screen when someone calls. Add a picture to any card, then drag and zoom it into place.")
            Text("A **contact info poster** writes what the call does not show: job title, company, department, groups, city and more. It is drawn again by itself when the card changes.")
            note("A poster reaches the iPhone through iCloud, which can take a few minutes. Removing one here does not remove it from the iPhone until you set another.")
            settings("Poster Settings…", .posters)
        case .tools:
            Text("An AI assistant that speaks MCP, such as Claude, can search and tidy your contacts for you. The **contacty** command does the same in Terminal.")
            Text("Both work through this app and only after you turn them on. Anything that deletes or merges shows what it will do first and waits for a yes.")
            note("What an AI assistant reads is sent to its own service.")
            settings("Turn On and Connect…", .tools)
        case .privacy:
            Text("Contacty has no account, no tracking and no server. The app itself cannot connect to the internet. A separate helper without access to your contacts asks GitHub for updates.")
            Text("**Undo** (⌘Z) takes back the last change: an edit, a merge, a deletion, a group. The last \(History.limit) changes are kept, even after you quit. A field that was changed again since then keeps its newer value.")
            Text("Cards are also copied to the backups folder before every edit, merge and deletion. To bring one back from there, choose **File › Import Cards** and pick its file.")
            Button("Show Backups", systemImage: "clock.arrow.circlepath") { book.showBackups() }
            settings("Privacy Settings…", .privacy)
        case .shortcuts:
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 10) {
                key("⌘N", "New contact"); key("⇧⌘N", "New group"); key("⌘F", "Search"); key("⌘E", "Edit Mode"); key("⌘I", "Import cards")
                key("⇧⌘U", "Unify values"); key("⌘R", "Refresh"); key("⌘Z", "Undo the last change"); key("⇧⌘Z", "Redo"); key("⌘⌫", "Delete the selected cards"); key("⌘,", "Settings"); key("⌘?", "Help")
            }
        case .problems:
            Text("**No contacts appear.** Check that Contacty is on in Privacy & Security, then Contacts.")
            Text("**Changes do not reach the iPhone.** Turn on Contacts in iCloud on both, with the same account. Cards kept only on this Mac do not sync.")
            Text("**A note does not open.** macOS lets only the Contacts app open notes. Allow Contacty to control it under Privacy & Security, then Automation.")
            Text("**The command or the AI assistant cannot connect.** Turn it on in Settings, and keep Contacty open.")
            settings("Check Permissions…", .privacy)
            Link("Report a Problem on GitHub", destination: Updates.issues)
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View { Label(text, systemImage: "info.circle").foregroundStyle(.secondary) }
    private func key(_ keys: String, _ text: LocalizedStringKey) -> some View {
        GridRow { Text(keys).font(.body.monospaced()).gridColumnAlignment(.trailing).environment(\.layoutDirection, .leftToRight); Text(text) }
    }
    private func settings(_ title: LocalizedStringKey, _ tab: SettingsTab) -> some View {
        Button(title, systemImage: "gearshape") { screen.settingsTab = tab; openSettings() }
    }
    /// Does it in the main window.
    private func action(_ title: LocalizedStringKey, _ symbol: String, _ work: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol) { openWindow(id: "main"); work() }
    }
}
