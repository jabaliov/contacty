import SwiftUI
import UniformTypeIdentifiers

/// The contact's poster with everything that can be done to it. Changes are saved at once, apart from the card's other fields.
struct PosterSection: View {
    @Environment(Book.self) private var book
    let person: Person
    @State private var picture: CGImage?
    @State private var loading = true
    @State private var editing = false
    @State private var removing = false
    @AppStorage("callerNote") private var withNote = false
    private var has: Bool { book.posters.contains(person.id) }

    var body: some View {
        if book.backend.canUsePosters {
            Section("Contact Poster") {
                HStack(alignment: .center, spacing: 16) {
                    Group {
                        if let picture { Image(decorative: picture, scale: 1).resizable().scaledToFill() }
                        else if has, loading { ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary) }
                        else { Image(systemName: has ? "textformat" : "person.crop.rectangle").font(.title2).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.quaternary) }
                    }
                    .frame(width: 84, height: 182).clipShape(.rect(cornerRadius: 14))
                    .accessibilityElement().accessibilityLabel(has ? tr("Poster of \(person.name)") : tr("No Poster"))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(!has ? tr("A picture that fills the iPhone screen during a call. This card has no poster.")
                             : picture == nil && !loading ? tr("A poster made of the letters of the name. The iPhone draws it, so there is no preview here.") : tr("Fills the iPhone screen during a call."))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button("Contact Info Poster", systemImage: "person.text.rectangle") {
                            Task { await book.makeCallerPosters([person], note: withNote) }
                        }
                        .disabled(book.callerInfo(person).isEmpty && !withNote)
                        .help("Writes on the poster what a call does not show: job title, company, department, groups and more, and saves it right away. It updates by itself when the card changes.")
                        HStack {
                            Button(has ? tr("Change Poster…") : tr("Add Poster…")) { editing = true }
                            Menu("More", systemImage: "ellipsis") {
                                Toggle("Write the note on the info poster", isOn: $withNote)
                                Divider()
                                Button("Save Poster as Picture…", systemImage: "square.and.arrow.down", action: export).disabled(picture == nil)
                                Button("Restore Previous Poster", systemImage: "arrow.uturn.backward") { Task { await book.restorePoster(person) } }
                                Divider()
                                Button("Remove Poster…", systemImage: "trash", role: .destructive) { removing = true }.disabled(!has)
                            }.labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize().help("More")
                        }
                    }
                    Spacer(minLength: 0)
                }
                .disabled(book.busy)
            }
            .task(id: "\(person.id) \(has) \(book.posterVersion)") {
                loading = true
                picture = has ? await book.posterPicture(person.id) : nil
                loading = false
            }
            .sheet(isPresented: $editing) { PosterEditor(person: person, current: picture).appLanguage() }
            .confirmationDialog(tr("Remove the poster of “\(person.name)”?"), isPresented: $removing) {
                Button("Remove Poster", role: .destructive) { Task { await book.removePosters([person]) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("It is removed from this Mac, and stays visible on the iPhone until you set another one or change it on the iPhone itself. A copy is kept, and “Restore Previous Poster” brings it back.") }
        }
    }

    private func export() {
        guard let picture else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]; panel.nameFieldStringValue = tr("Poster of \(person.name).jpg")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try PosterImage.encode(picture, .jpeg, 0.92).write(to: url) } catch { book.message = tr("The picture was not saved: \(error.localizedDescription)") }
    }
}

/// Choose a picture, place it on the phone's screen, save.
struct PosterEditor: View {
    @Environment(Book.self) private var book
    @Environment(\.dismiss) private var dismiss
    let person: Person
    let current: CGImage?
    @State private var picture: CGImage?
    @State private var crop = PosterCrop()
    @State private var start: PosterCrop?
    @State private var picking = false
    /// Saving the poster as it already is would only lose quality.
    @State private var changed = false
    @State private var problem: String?
    private let shown = CGSize(width: 208, height: 450)

    var body: some View {
        VStack(spacing: 16) {
            Text("Poster of “\(person.name)”").font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
            preview
            HStack {
                Image(systemName: "minus.magnifyingglass").accessibilityHidden(true)
                Slider(value: Binding { crop.zoom } set: { zoom(to: $0) }, in: 1...5) { Text("Zoom") }.labelsHidden()
                Image(systemName: "plus.magnifyingglass").accessibilityHidden(true)
            }
            .foregroundStyle(.secondary).frame(width: 260).disabled(picture == nil)
            HStack {
                Button("Choose Picture…") { picking = true }
                if person.hasPhoto { Button("Use Card Photo", action: useCardPhoto) }
            }
        }
        .padding(20).frame(width: 440)
        .disabled(book.busy)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { if case .success(let url) = $0 { open(url) } }
        .alert(tr("The Poster Was Not Saved"), isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { Text(problem ?? "") }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save Poster", action: save).keyboardShortcut(.defaultAction).disabled(picture == nil || !changed || book.busy)
            }
        }
        .onAppear { picture = current }
        .onChange(of: crop) { changed = true }
    }

    private var preview: some View {
        ZStack(alignment: .topLeading) {
            if let picture {
                let size = CGSize(width: picture.width, height: picture.height), part = crop.frame(in: size), scale = shown.width / part.width
                Image(decorative: picture, scale: 1).resizable().interpolation(.high)
                    .frame(width: size.width * scale, height: size.height * scale)
                    .offset(x: -part.minX * scale, y: -part.minY * scale)
                Text(person.name).font(.title2.weight(.semibold)).foregroundStyle(.white).shadow(radius: 4).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.6).padding(.horizontal, 12)
                    .frame(width: shown.width).padding(.top, 54).allowsHitTesting(false)
            } else {
                ContentUnavailableView("Choose a Picture", systemImage: "photo", description: Text("Or drag one here.")).frame(width: shown.width, height: shown.height)
            }
        }
        .frame(width: shown.width, height: shown.height, alignment: .topLeading)
        // Pictures are placed from the left whatever the language.
        .environment(\.layoutDirection, .leftToRight)
        .background(.quaternary).clipShape(.rect(cornerRadius: 32)).contentShape(.rect(cornerRadius: 32))
        .gesture(DragGesture().onChanged { g in
            guard let picture else { return }
            let from = start ?? crop
            start = from
            crop = from.dragged(g.translation, in: CGSize(width: picture.width, height: picture.height), shown: shown.width)
        }.onEnded { _ in start = nil })
        .focusable(picture != nil).onMoveCommand { direction in
            let step = 0.02 / crop.zoom
            switch direction {
            case .left: move(step, 0)
            case .right: move(-step, 0)
            case .up: move(0, step)
            case .down: move(0, -step)
            @unknown default: break
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            open(url)
            return true
        }
        .accessibilityElement().accessibilityLabel("Poster preview").accessibilityHint("Drag to move the picture, or use the arrow keys")
        .help("Drag to move the picture")
    }

    private func move(_ x: Double, _ y: Double) {
        guard let picture else { return }
        crop = PosterCrop(zoom: crop.zoom, x: crop.x + x, y: crop.y + y).settled(in: CGSize(width: picture.width, height: picture.height))
    }
    private func zoom(to value: Double) { crop.zoom = value; move(0, 0) }
    private func use(_ data: Data?) {
        guard let image = data.flatMap(PosterImage.picture) else { problem = tr("Could not read the picture."); return }
        picture = image; crop = PosterCrop(); changed = true
    }
    private func open(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        use(try? Data(contentsOf: url))
    }
    private func useCardPhoto() { use(try? book.backend.fullCard(person.id).imageData) }
    private func save() {
        guard let picture else { return }
        Task {
            if await book.setPoster(picture, crop: crop, for: [person]) { dismiss() } else { problem = book.message; book.message = nil }
        }
    }
}
