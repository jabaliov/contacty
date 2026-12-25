import Contacts
import SwiftUI

enum SettingsTab: String { case general, posters, tools, privacy }

struct SettingsView: View {
    @Environment(Screen.self) private var screen
    var body: some View {
        @Bindable var screen = screen
        TabView(selection: $screen.settingsTab) {
            Tab("General", systemImage: "gearshape", value: .general) { GeneralSettings() }
            Tab("Posters", systemImage: "person.crop.rectangle.stack", value: .posters) { PosterSettings() }
            Tab("AI and Command Line", systemImage: "terminal", value: .tools) { ToolSettings() }
            Tab("Privacy and Backups", systemImage: "hand.raised", value: .privacy) { PrivacySettings() }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 480)
    }
}

private struct GeneralSettings: View {
    @Environment(Screen.self) private var screen
    @Environment(Updates.self) private var updates
    @State private var language = AppLanguage.chosen
    /// What the app was started with; another choice needs a relaunch.
    private static let started = AppLanguage.chosen

    var body: some View {
        @Bindable var screen = screen
        @Bindable var updates = updates
        Form {
            Section {
                Picker("Language", selection: $language) { ForEach(AppLanguage.allCases) { Text($0.title).tag($0) } }
                if language != Self.started {
                    LabeledContent("Contacty needs to reopen to change its language.") {
                        Button("Relaunch Now") { Task { await Updates.relaunch() } }
                    }
                }
            }
            .onChange(of: language) { AppLanguage.chosen = language }
            Section {
                Toggle(isOn: $screen.editing) {
                    Text("Edit Mode")
                    Text("Opens each card ready to edit. You can also press ⌘E in the main window.")
                }
            }
            Section("Updates") {
                Toggle(isOn: $updates.automatic) {
                    Text("Check for updates automatically")
                    Text("Asks GitHub once a day. Nothing about you or your contacts is sent.")
                }
                LabeledContent {
                    switch updates.state {
                    case .checking, .installing: ProgressView().controlSize(.small)
                    case .available: Button("Install and Relaunch") { Task { await updates.install() } }
                    default: Button("Check Now") { Task { await updates.check() } }
                    }
                } label: {
                    Text("Version \(Updates.current)")
                    switch updates.state {
                    case .upToDate: Text("You have the latest version.")
                    case .available(let version): Text("Version \(version) is available.")
                    case .installing: Text("Installing the update…")
                    case .failed(let why): Text(why)
                    default: EmptyView()
                    }
                }
                if case .failed = updates.state { Link("Open GitHub", destination: Updates.page) }
            }
        }
    }
}

private struct PosterSettings: View {
    @Environment(Book.self) private var book
    @AppStorage("callerNote") private var withNote = false
    var body: some View {
        Form {
            if !book.backend.canUsePosters { Text("This version of macOS does not offer contact posters.") }
            Section {
                Toggle(isOn: $withNote) {
                    Text("Write the note on the info poster")
                    Text("Anyone near your iPhone can read the poster when a call comes in, so this is off unless you turn it on.")
                }
            } footer: {
                Text("An info poster shows what a call does not: job title, company, department, groups and more. It is drawn again by itself when the card changes. To make one, choose Contact Info Poster on a card, or select several cards.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct ToolSettings: View {
    @Environment(Remote.self) private var remote
    static var mcpJSON: String {
        """
        {
          "mcpServers": {
            "contacty": { "command": "\(Remote.helper)", "args": ["mcp"] }
          }
        }
        """
    }
    static let claudeCode = "claude mcp add --scope user contacty -- \(Remote.helper) mcp"
    static let link = "sudo mkdir -p /usr/local/bin && sudo ln -sf \(Remote.helper) /usr/local/bin/contacty"

    var body: some View {
        @Bindable var remote = remote
        Form {
            Section {
                Toggle(isOn: $remote.enabled) {
                    Text("Allow AI assistants and the command line")
                    Text("While this is on, apps and commands that you run on this Mac can read and change your contacts through Contacty. An AI assistant sends what it reads to its own service.")
                }
                if let problem = remote.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            Section("Connect") {
                CopyRow(title: tr("Claude Code"), detail: tr("Paste into Terminal"), text: Self.claudeCode)
                CopyRow(title: tr("Claude Desktop, Cursor and others"), detail: tr("Paste into the app’s MCP settings file"), text: Self.mcpJSON)
                CopyRow(title: tr("The contacty command"), detail: tr("Paste into Terminal, then try: contacty help"), text: Self.link)
            }.disabled(!remote.enabled)
        }
    }
}

private struct CopyRow: View {
    let title: String, detail: String, text: String
    @State private var copied = false
    var body: some View {
        LabeledContent {
            Button(copied ? tr("Copied") : tr("Copy"), systemImage: copied ? "checkmark" : "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            }
        } label: { Text(title); Text(detail) }
    }
}

private struct PrivacySettings: View {
    @Environment(Book.self) private var book
    @State private var backups: (count: Int, bytes: Int)?
    private func open(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!) }

    var body: some View {
        Form {
            Section("Permissions") {
                LabeledContent {
                    if book.access == .granted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else { Button("Turn On…") { Task { await book.requestAccess() } } }
                } label: { Text("Contacts"); Text("Needed to show and edit your cards.") }
                LabeledContent {
                    Button("Open Settings…") { open("Privacy_Automation") }
                } label: { Text("Automation"); Text("Used only to read and keep notes, which macOS lets only the Contacts app open.") }
            }
            Section("Backups") {
                LabeledContent {
                    Button("Show in Finder") { book.showBackups() }
                } label: {
                    Text("Backups on this Mac")
                    if let backups { Text("\(backups.count) files, \(backups.bytes.formatted(.byteCount(style: .file, spellsOutZero: false).locale(.app)))") }
                }
                Text("Cards are copied here before every edit, merge and deletion. To bring one back, choose File › Import Cards and pick its file. Delete old files whenever you like.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Issues") {
                LabeledContent {
                    Button("Show Again") { book.restoreIgnored() }.disabled(book.ignoredCount == 0)
                } label: { Text("Ignored issues"); Text(book.ignoredCount, format: .number) }
            }
        }
        .task { backups = await book.backupSize() }
    }
}
