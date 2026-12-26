import AppKit
import Contacts
import Observation

/// Lets the `contacty` command-line tool and its MCP server work through this app, so they share its permission,
/// its already loaded cards and its backups. It listens on this Mac only (127.0.0.1). The port and two secrets, new at
/// every launch, are in a file that only the same Mac user can read; whoever lacks them gets no answer.
@MainActor @Observable final class Remote {
    private let book: Book
    private let path: String?
    @ObservationIgnored private var listener: Int32 = -1
    @ObservationIgnored private var last: Task<Data, Never>?
    /// Off until it is turned on in Settings: any program of the same user could then read the contacts through it.
    var enabled = Launch.demo || UserDefaults.standard.bool(forKey: "allowTools") {
        didSet { if !Launch.demo { UserDefaults.standard.set(enabled, forKey: "allowTools") }; enabled ? start() : stop() }
    }
    private(set) var problem: String?

    init(_ book: Book) {
        self.book = book
        // Tests run inside the app and must not answer anyone.
        if Launch.testing { path = nil; return }
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        path = home + "/.contacty/" + (Launch.demo ? "demo.json" : "app.json")
    }

    static let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/contacty").path

    func start() {
        guard enabled, listener < 0, let path else { return }
        problem = nil
        do {
            let folder = (path as NSString).deletingLastPathComponent
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let ready = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && listen(fd, 16) == 0 && getsockname(fd, $0, &size) == 0 }
            }
            guard ready else { let e = errno; close(fd); throw POSIXError(.init(rawValue: e) ?? .EIO) }
            // The app proves itself with `hello`, then the tool with `key`.
            let hello = Data(Self.secret().utf8), key = Data(Self.secret().utf8)
            let card: [String: Any] = ["language": AppLanguage.isArabic ? "ar" : "en", "port": Int(UInt16(bigEndian: address.sin_port)), "hello": String(decoding: hello, as: UTF8.self),
                                       "key": String(decoding: key, as: UTF8.self)]
            do {
                try? FileManager.default.removeItem(atPath: path)
                guard FileManager.default.createFile(atPath: path, contents: try JSONSerialization.data(withJSONObject: card),
                                                     attributes: [.posixPermissions: 0o600]) else { throw POSIXError(.EACCES) }
            } catch { close(fd); throw error }
            listener = fd
            Thread.detachNewThread { [weak self] in
                while true {
                    let client = accept(fd, nil, nil)
                    if client < 0 { if errno == EINTR || errno == ECONNABORTED { continue }; return }
                    var on: Int32 = 1
                    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                    DispatchQueue.global(qos: .userInitiated).async {
                        let file = FileHandle(fileDescriptor: client, closeOnDealloc: true)
                        // The client sends its key and one request, closes its side, and reads the answer.
                        guard (try? file.write(contentsOf: hello)) != nil, let all = try? file.readToEnd(),
                              all.count > key.count, zip(all, key).reduce(0, { $0 | ($1.0 ^ $1.1) }) == 0 else { return }
                        let request = Data(all.dropFirst(key.count))
                        Task { [weak self] in
                            guard let answer = await self?.answer(request) else { return }
                            try? file.write(contentsOf: answer)
                            try? file.close()
                        }
                    }
                }
            }
        } catch { problem = tr("Could not open the tools channel: \(error.localizedDescription)"); NSLog("Contacty tools: %@", "\(error)") }
    }

    private static func secret() -> String { UUID().uuidString + UUID().uuidString }

    func stop() {
        guard listener >= 0 else { return }
        shutdown(listener, SHUT_RDWR); close(listener); listener = -1
        if let path { try? FileManager.default.removeItem(atPath: path) }
    }

    /// Requests run one after another, so two tools can never change the same card at once.
    func answer(_ request: Data) async -> Data {
        let before = last
        let mine = Task { @MainActor () -> Data in
            _ = await before?.value
            let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "contacty")
            defer { ProcessInfo.processInfo.endActivity(awake) }
            var reply: [String: Any]
            do {
                guard let root = try JSONSerialization.jsonObject(with: request) as? [String: Any], let tool = root["tool"] as? String else {
                    throw Failure(tr("The request was not understood."))
                }
                reply = ["result": try await self.perform(tool, root["args"] as? [String: Any] ?? [:])]
            } catch { reply = ["error": error.localizedDescription] }
            return (try? JSONSerialization.data(withJSONObject: reply, options: [.withoutEscapingSlashes])) ?? Data()
        }
        last = mine
        return await mine.value
    }

    private func perform(_ tool: String, _ args: [String: Any]) async throws -> Any {
        for _ in 0..<600 where !book.loaded && book.access == .granted { try await Task.sleep(for: .milliseconds(100)) }
        guard book.access == .granted else { throw Failure(tr("Contacty does not have permission to use your contacts. Open the app, allow it, then try again.")) }
        guard book.loaded else { throw Failure(tr("Contacts are still loading. Try again in a moment.")) }
        for _ in 0..<600 where book.busy { try await Task.sleep(for: .milliseconds(100)) }
        guard !book.busy else { throw Failure(tr("Contacty is busy with something else. Try again in a moment.")) }
        return try await Tools(book: book).run(tool, Args(args))
    }
}

struct Args {
    let values: [String: Any]
    init(_ values: [String: Any]) { self.values = values.filter { !($0.value is NSNull) } }

    /// A misspelled option must fail, not be silently skipped.
    func only(_ keys: String...) throws {
        let extra = values.keys.filter { !keys.contains($0) }.sorted()
        if !extra.isEmpty { throw Failure(tr("Unknown option: \(extra.joined(separator: ", ")). Available: \(keys.joined(separator: ", "))")) }
    }
    func has(_ key: String) -> Bool { values[key] != nil }
    func text(_ key: String) throws -> String? {
        guard let v = values[key] else { return nil }
        guard let s = v as? String else { throw Failure(tr("“\(key)” must be text.")) }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func need(_ key: String) throws -> String {
        guard let s = try text(key), !s.isEmpty else { throw Failure(tr("“\(key)” is required.")) }
        return s
    }
    func flag(_ key: String) throws -> Bool? {
        guard let v = values[key] else { return nil }
        guard let b = v as? Bool else { throw Failure(tr("“\(key)” must be true or false.")) }
        return b
    }
    func number(_ key: String, _ standard: Int, in range: ClosedRange<Int>) throws -> Int {
        guard let v = values[key] else { return standard }
        guard let n = v as? Int, range.contains(n) else { throw Failure(tr("“\(key)” must be between \(range.lowerBound) and \(range.upperBound).")) }
        return n
    }
    func texts(_ key: String) throws -> [String] {
        guard let v = values[key] else { return [] }
        if let s = v as? String { return [s] }
        guard let list = v as? [String] else { throw Failure(tr("“\(key)” must be a list of texts.")) }
        return list
    }
    func objects(_ key: String) throws -> [Args] {
        guard let v = values[key] else { return [] }
        if let one = v as? [String: Any] { return [Args(one)] }
        guard let list = v as? [[String: Any]] else { throw Failure(tr("“\(key)” must be a list of items.")) }
        return list.map(Args.init)
    }
}

/// The operations offered to the command line and to AI assistants. CLI/Catalog.swift describes them.
@MainActor struct Tools {
    let book: Book
    private var data: Snapshot { book.data }

    func run(_ tool: String, _ a: Args) async throws -> Any {
        switch tool {
        case "overview": try a.only(); return overview()
        case "search_contacts": return try search(a)
        case "get_contacts": return try details(a)
        case "list_companies":
            try a.only("query")
            let q = Normalize.text(try a.text("query") ?? "")
            return ["companies": book.companies.filter { q.isEmpty || $0.id.contains(q) }.map { ["name": $0.name, "count": $0.count] as [String: Any] }]
        case "list_values":
            try a.only("field", "query")
            if try a.need("field") == "phone_code" {
                return ["values": data.values(Facet.code).map { ["value": $0.id, "name": $0.name, "contacts": $0.count] as [String: Any] }]
            }
            for (name, list) in [("email_domain", data.emailDomains), ("phone_beginning", data.phoneBeginnings)] where try a.need("field") == name {
                let q = try a.text("query") ?? ""
                return ["values": list.filter { q.isEmpty || $0.name.contains(q.lowercased()) }.map { ["value": $0.name, "contacts": $0.count] as [String: Any] }]
            }
            let f = try field(a.need("field")), q = f.key(try a.text("query") ?? "")
            return ["values": data.values(f).filter { q.isEmpty || $0.id.contains(q) }.map { ["value": $0.name, "contacts": $0.count] as [String: Any] }]
        case "rename_value":
            try a.only("field", "from", "to")
            let f = try field(a.need("field")), from = try a.need("from"), to = try a.text("to") ?? ""
            guard let v = data.values(f).first(where: { $0.id == f.key(from) }) else { throw Failure(tr("No card has “\(from)” in \(f.title).")) }
            _ = try await saving { await book.replace(f, v.id, with: to) }
            return ["field": f.rawValue, "from": v.name, "to": to, "contacts": v.count] as [String: Any]
        case "set_company_by_email": return try await companyByEmail(a)
        case "replace_phone_beginning": return try await phoneBeginning(a)
        case "value_to_group": return try await valueToGroup(a)
        case "group_to_value": return try await groupToValue(a)
        case "get_picture": return try await picture(a)
        case "set_poster": return try await setPoster(a)
        case "create_contacts": return try await create(a)
        case "update_contacts": return try await update(a)
        case "rename_company": return try await renameCompany(a)
        case "create_group", "rename_group", "delete_group": return try await group(tool, a)
        case "find_issues": return try issues(a)
        case "fix_issues": return try await fix(a)
        case "unify_numbers": return try await unify(a)
        case "merge_contacts": return try await merge(a)
        case "delete_contacts": return try await delete(a)
        case "list_changes": return try changes(a)
        case "undo", "redo": return try await travel(back: tool == "undo", a)
        default: throw Failure(tr("Unknown command: \(tool)"))
        }
    }

    // MARK: Finding things

    /// Short identifiers are easier on people and on AI models; any unique beginning is accepted back.
    private func shortID(_ id: String) -> String {
        let short = String(id.prefix(12))
        return data.people.lazy.filter { $0.id.hasPrefix(short) }.prefix(2).count == 1 ? short : id
    }
    private func people(_ ids: [String]) throws -> [Person] {
        guard !ids.isEmpty else { throw Failure(tr("“ids” is required.")) }
        var seen = Set<String>()
        return try ids.compactMap { raw in
            let id = raw.trimmingCharacters(in: .whitespaces).uppercased()
            guard id.count >= 6 else { throw Failure(tr("The id “\(raw)” is too short. Use the id shown in the search results.")) }
            let found = data.people.filter { $0.id.uppercased().hasPrefix(id) }
            guard let p = found.first else { throw Failure(tr("No card has the id “\(raw)”.")) }
            guard found.count == 1 else { throw Failure(tr("The id “\(raw)” matches more than one card. Use the full id.")) }
            return seen.insert(p.id).inserted ? p : nil
        }
    }
    private func account(_ name: String?) throws -> Account {
        guard let name, !name.isEmpty else {
            guard let a = data.account(book.homeAccountID) ?? data.accounts.first else { throw Failure(tr("There is no contacts account.")) }
            return a
        }
        let found = data.accounts.filter { $0.id == name || Normalize.text($0.name) == Normalize.text(name) }
        guard found.count == 1 else { throw Failure(tr("The account “\(name)” is not clear. Available: \(data.accounts.map(\.name).joined(separator: tr(", ")))")) }
        return found[0]
    }
    private func group(_ name: String, in accountID: String? = nil) throws -> GroupInfo {
        let all = data.accounts.filter { accountID == nil || $0.id == accountID }.flatMap(\.groups)
        let found = all.filter { $0.id == name || Normalize.text($0.name) == Normalize.text(name) }
        guard !found.isEmpty else { throw Failure(accountID == nil
            ? tr("There is no group “\(name)”. Available: \(all.map(\.name).joined(separator: tr(", ")))")
            : tr("There is no group “\(name)” in this card’s account. Available: \(all.map(\.name).joined(separator: tr(", ")))")) }
        guard found.count == 1 else { throw Failure(tr("There is more than one group named “\(name)”. Use its id from overview.")) }
        return found[0]
    }

    private func brief(_ p: Person) -> [String: Any] {
        var d: [String: Any] = ["id": shortID(p.id), "name": p.name]
        if !p.organization.isEmpty { d["company"] = p.organization }
        if !p.card.jobTitle.isEmpty { d["job_title"] = p.card.jobTitle }
        if p.hasPhone { d["phones"] = p.card.phoneNumbers.map(\.value.stringValue) }
        if p.hasEmail { d["emails"] = p.card.emailAddresses.map { $0.value as String } }
        if !p.groupIDs.isEmpty { d["groups"] = p.groupIDs.compactMap { data.group($0)?.name }.sorted() }
        return d
    }
    private func fresh(_ ids: [String]) -> [[String: Any]] {
        let now = Dictionary(data.people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { now[$0] }.map(brief)
    }

    private func overview() -> Any {
        ["contacts": data.people.count,
         "accounts": data.accounts.map { a in
             ["name": a.name, "only_on_this_mac": a.isLocal, "contacts": data.people.count { $0.accountID == a.id },
              "groups": a.groups.map { g in ["id": g.id, "name": g.name, "contacts": data.people.count { $0.groupIDs.contains(g.id) }] as [String: Any] }] as [String: Any]
         },
         "companies": book.companies.count,
         "issues": Dictionary(grouping: book.issues, by: \.kind.rawValue).mapValues(\.count)] as [String: Any]
    }

    private func search(_ a: Args) throws -> Any {
        try a.only("query", "group", "company", "account", "prefix", "suffix", "phone_code", "city", "region", "country", "job", "department", "filters", "has_poster", "ungrouped", "limit", "offset")
        let conditions = try a.texts("filters").map { raw in
            guard let c = Condition(rawValue: raw) else { throw Failure(tr("Unknown filter “\(raw)”. Available: \(Condition.allCases.map(\.rawValue).joined(separator: ", "))")) }
            return c
        }
        var found = data.people(in: try a.flag("ungrouped") == true ? .ungrouped : .all, query: try a.text("query") ?? "", conditions: Set(conditions))
        if let g = try a.text("group") { let id = try group(g).id; found = found.filter { $0.groupIDs.contains(id) } }
        if let c = try a.text("company") { let key = Normalize.text(c); found = found.filter { Normalize.text($0.organization) == key } }
        for facet in Facet.all {
            guard var v = try a.text(facet.id) else { continue }
            // "966" and "+966" are the same code.
            if facet == .code, !v.isEmpty, v.allSatisfy(\.isNumber) { v = "+" + v }
            found = found.filter { facet.matches($0.card, v) }
        }
        if let n = try a.text("account") { let id = try account(n).id; found = found.filter { $0.accountID == id } }
        if let want = try a.flag("has_poster") { found = found.filter { book.posters.contains($0.id) == want } }
        let offset = try a.number("offset", 0, in: 0...1_000_000), limit = try a.number("limit", 50, in: 1...500)
        let page = found.dropFirst(offset).prefix(limit)
        var d: [String: Any] = ["total": found.count, "contacts": page.map(brief)]
        if offset + page.count < found.count { d["next_offset"] = offset + page.count }
        return d
    }

    private func details(_ a: Args) throws -> Any {
        try a.only("ids", "include_note")
        let list = try people(a.texts("ids"))
        guard list.count <= 100 else { throw Failure(tr("The most cards in one request is 100.")) }
        let notes = try a.flag("include_note") == true
        return ["contacts": try list.map { p in
            let c = p.card
            var d = brief(p)
            d["id"] = p.id
            d["account"] = data.account(p.accountID)?.name
            d["is_company"] = c.contactType == .organization
            d["has_photo"] = p.hasPhoto
            d["has_poster"] = book.posters.contains(p.id)
            let card = c.mutableCopy() as! CNMutableContact
            for (key, path) in Self.simple where !card[keyPath: path].isEmpty { d[key] = card[keyPath: path] }
            for kind in CardList.allCases {
                let rows = kind.read(c)
                if !rows.isEmpty || kind == .phones || kind == .emails { d[kind.rawValue] = rows }
            }
            if let b = CardList.text(c.birthday) { d["birthday"] = b }
            if let h = c.nonGregorianBirthday, h.calendar?.identifier == .islamicUmmAlQura || h.calendar?.identifier == .islamic, let t = CardList.text(h) {
                d["hijri_birthday"] = t
            }
            if notes { d["note"] = try book.backend.note(p.id) }
            return d
        }]
    }

    /// The photo or the poster as a JPEG. Reduced unless `full`, since assistants look at it inside the conversation.
    private func picture(_ a: Args) async throws -> Any {
        try a.only("id", "kind", "full")
        let p = try people([a.need("id")])[0], kind = try a.text("kind") ?? "poster"
        guard ["poster", "photo"].contains(kind) else { throw Failure(tr("“kind” is poster or photo.")) }
        let image: CGImage?
        if kind == "photo" { image = try book.backend.fullCard(p.id).imageData.flatMap(PosterImage.picture) } else {
            guard let poster = try await book.poster(p.id) else { throw Failure(tr("“\(p.name)” has no poster.")) }
            image = PosterImage.image(poster)
            if image == nil { throw Failure(tr("The poster of “\(p.name)” is made of the letters of the name, so there is no picture of it.")) }
        }
        guard var image else { throw Failure(tr("“\(p.name)” has no photo.")) }
        let longest = max(image.width, image.height)
        if try a.flag("full") != true, longest > 1000 { image = try PosterImage.scaled(image, 1000 / Double(longest)) }
        return ["id": shortID(p.id), "name": p.name, "kind": kind, "width": image.width, "height": image.height,
                "jpeg": try PosterImage.encode(image, .jpeg, 0.9).base64EncodedString()] as [String: Any]
    }

    // MARK: Undo

    private func describe(_ e: History.Entry) -> [String: Any] {
        let people = Set(e.cards.map(book.history.current))
        return ["id": e.id, "change": e.title, "date": e.date.ISO8601Format(), "contacts_changed": e.cards.count,
                "contacts": data.people.filter { people.contains($0.id) }.prefix(20).map(brief)]
    }
    private func changes(_ a: Args) throws -> Any {
        try a.only("limit")
        let limit = try a.number("limit", 10, in: 1...History.limit)
        return ["can_undo": book.history.undo.suffix(limit).reversed().map(describe), "can_redo": book.history.redo.suffix(limit).reversed().map(describe)] as [String: Any]
    }
    private func travel(back: Bool, _ a: Args) async throws -> Any {
        try a.only("id", "confirm")
        guard let e = back ? book.nextUndo : book.nextRedo else { throw Failure(back ? tr("There is nothing to undo.") : tr("There is nothing to redo.")) }
        // Another change may have come between the preview and the yes.
        if let id = try a.text("id"), id != e.id { throw Failure(tr("The last change is not the one you asked for any more. Look at it again with list_changes.")) }
        guard try a.flag("confirm") == true else { return ["needs_confirmation": true, (back ? "would_undo" : "would_redo"): describe(e)] as [String: Any] }
        let note = try await saving { await book.travel(back: back) }
        var d: [String: Any] = [(back ? "undone" : "redone"): e.title, "contacts_changed": e.cards.count, "contacts": fresh(e.cards.prefix(50).map(book.history.current))]
        if let note { d["note"] = note }
        return d
    }

    // MARK: Changing things

    private func setPoster(_ a: Args) async throws -> Any {
        try a.only("ids", "action", "image", "use_photo", "include_note", "zoom", "x", "y", "confirm")
        guard book.backend.canUsePosters else { throw Failure(tr("This version of macOS does not offer contact posters.")) }
        let list = try people(a.texts("ids")), action = try a.text("action") ?? "set"
        guard list.count <= 50 else { throw Failure(tr("The most cards in one request is 50.")) }
        func fraction(_ key: String, _ standard: Double, _ range: ClosedRange<Double>) throws -> Double {
            guard let v = a.values[key] else { return standard }
            guard let n = (v as? NSNumber)?.doubleValue, range.contains(n) else { throw Failure(tr("“\(key)” must be between \(String(format: "%g", range.lowerBound)) and \(String(format: "%g", range.upperBound)).")) }
            return n
        }
        switch action {
        case "set":
            let crop = PosterCrop(zoom: try fraction("zoom", 1, 1...10), x: try fraction("x", 0.5, 0...1), y: try fraction("y", 0.5, 0...1))
            if try a.flag("use_photo") == true {
                guard !a.has("image") else { throw Failure(tr("Choose “image” or “use_photo”, not both.")) }
                let pictures = try list.map { p in
                    guard let i = try book.backend.fullCard(p.id).imageData.flatMap(PosterImage.picture) else { throw Failure(tr("“\(p.name)” has no photo.")) }
                    return (p, i)
                }
                for (p, i) in pictures { _ = try await saving { await book.setPoster(i, crop: crop, for: [p]) } }
            } else {
                guard let image = Data(base64Encoded: try a.need("image"), options: .ignoreUnknownCharacters).flatMap(PosterImage.picture) else { throw Failure(tr("“image” is not a valid picture.")) }
                _ = try await saving { await book.setPoster(image, crop: crop, for: list) }
            }
        case "info":
            let note = try a.flag("include_note") ?? false
            // Cards with nothing to write are named, not silently skipped.
            let empty = try list.filter { book.callerInfo($0, note: note ? try book.backend.note($0.id) : "").isEmpty }, ids = Set(empty.map(\.id))
            let rest = list.filter { !ids.contains($0.id) }
            if rest.isEmpty { throw Failure(tr("These cards have nothing else to write on a poster.")) }
            _ = try await saving { await book.makeCallerPosters(rest, note: note) }
            var d: [String: Any] = ["updated": rest.count, "contacts": fresh(rest.map(\.id))]
            if !empty.isEmpty { d["nothing_to_write"] = empty.map(\.name) }
            return d
        case "restore": for p in list { _ = try await saving { await book.restorePoster(p) } }
        case "remove":
            let having = list.filter { book.posters.contains($0.id) }
            guard try a.flag("confirm") == true else { return ["needs_confirmation": true, "would_remove_poster_of": having.map(brief)] as [String: Any] }
            if !having.isEmpty { _ = try await saving { await book.removePosters(having) } }
            return ["removed": having.map(\.name), "note": tr("Removed from this Mac. It stays visible on the iPhone until another one is set or it is changed on the iPhone.")] as [String: Any]
        default: throw Failure(tr("“action” is set, info, remove or restore."))
        }
        return ["updated": list.count, "contacts": fresh(list.map(\.id))] as [String: Any]
    }

    /// What an assignment does, for the caller to show before it happens.
    private func describe(_ plan: Assignment, _ keep: Bool) -> [String: Any] {
        ["empty_now": plan.empty.count, "same_already": plan.same.count, (keep ? "kept_other_values" : "would_replace_other_values"):
            plan.replaced.map { ["value": $0.name, "contacts": $0.count] as [String: Any] }]
    }

    private func companyByEmail(_ a: Args) async throws -> Any {
        try a.only("domains", "company", "keep_existing", "confirm")
        let domains = Set(try a.texts("domains").map(Mail.clean).filter { !$0.isEmpty }), company = try a.need("company"), keep = try a.flag("keep_existing") ?? false
        guard !domains.isEmpty else { throw Failure(tr("“domains” is required.")) }
        let known = Set(data.emailDomains.map(\.id))
        if let no = domains.first(where: { !known.contains($0) }) { throw Failure(tr("No email ends with @\(no).")) }
        let people = data.people(domains: domains), plan = Assignment(.company, company, people), targets = plan.targets(keepOthers: keep)
        guard try a.flag("confirm") == true else {
            return describe(plan, keep).merging(["needs_confirmation": true, "would_update": targets.count, "company": company]) { $1 }
        }
        if !targets.isEmpty { _ = try await saving { await book.bulkEdit(targets, [.company: company]) } }
        return ["updated": targets.count, "company": company, "contacts": fresh(targets.prefix(50).map(\.id))] as [String: Any]
    }

    private func phoneBeginning(_ a: Args) async throws -> Any {
        try a.only("from", "to", "ids", "confirm")
        func clean(_ raw: String) throws -> String {
            guard let s = PhonePrefix.compact(raw), s.contains(where: \.isNumber) else { throw Failure(tr("“\(raw)” is not the beginning of a number.")) }
            return s
        }
        let from = try a.texts("from").map(clean), to = try clean(a.need("to"))
        guard !from.isEmpty else { throw Failure(tr("“from” is required.")) }
        let people = a.has("ids") ? try people(a.texts("ids")) : data.people, plan = PhonePrefix.plan(people, from: from, to: to)
        var d: [String: Any] = ["left_as_is_wrong_length": plan.wrong]
        guard try a.flag("confirm") == true else {
            d["needs_confirmation"] = true; d["would_change_numbers"] = plan.numbers; d["would_change_contacts"] = plan.people.count
            d["examples"] = plan.samples.map { ["before": $0.before, "after": $0.after] }
            return d
        }
        if plan.numbers > 0 { _ = try await saving { _ = await book.replacePrefixes(from, with: to, of: people) } }
        d["changed_numbers"] = plan.numbers; d["changed_contacts"] = plan.people.count
        return d
    }

    private func valueToGroup(_ a: Args) async throws -> Any {
        try a.only("field", "value", "group")
        let f = try field(a.need("field")), raw = try a.need("value")
        guard let v = data.values(f).first(where: { $0.id == f.key(raw) }) else { throw Failure(tr("No card has “\(raw)” in the field \(f.title).")) }
        let name = try a.text("group") ?? v.name, people = data.people(f, v.id)
        var groups: [GroupInfo] = []
        _ = try await saving { groups = await book.makeGroup(name, with: people) }
        return ["group": name, "contacts": people.count, "groups": groups.map { ["id": $0.id, "account": data.account($0.accountID)?.name ?? ""] }] as [String: Any]
    }

    private func groupToValue(_ a: Args) async throws -> Any {
        try a.only("group", "field", "value", "keep_existing", "delete_group", "confirm")
        let g = try group(a.need("group")), f = try field(a.need("field")), keep = try a.flag("keep_existing") ?? false
        let value = try a.text("value") ?? g.name, delete = try a.flag("delete_group") ?? false
        guard !value.isEmpty else { throw Failure(tr("“value” is empty.")) }
        let plan = Assignment(f, value, data.people(in: .group(g.id))), count = plan.targets(keepOthers: keep).count
        guard plan.empty.count + plan.same.count + plan.other.count > 0 else { throw Failure(tr("The group “\(g.name)” is empty.")) }
        guard try a.flag("confirm") == true else {
            return describe(plan, keep).merging(["needs_confirmation": true, "would_update": count, "field": f.rawValue, "value": value, "would_delete_group": delete]) { $1 }
        }
        _ = try await saving { _ = await book.turn(g, into: f, value, keepOthers: keep, deleting: delete) }
        return ["updated": count, "field": f.rawValue, "value": value, "group_deleted": delete] as [String: Any]
    }

    /// Book reports trouble to the window; here it goes back to the caller instead.
    private func saving(_ work: () async -> Void) async throws -> String? {
        let box = Book.Report()
        await Book.$report.withValue(box) { await work() }
        if box.failed { throw Failure(box.text ?? tr("Saving did not finish.")) }
        return box.text
    }

    private static let simple: [(String, ReferenceWritableKeyPath<CNMutableContact, String>)] = [
        ("prefix", \.namePrefix), ("given", \.givenName), ("middle", \.middleName), ("family", \.familyName), ("suffix", \.nameSuffix),
        ("nickname", \.nickname), ("previous_family", \.previousFamilyName), ("phonetic_given", \.phoneticGivenName),
        ("phonetic_middle", \.phoneticMiddleName), ("phonetic_family", \.phoneticFamilyName), ("phonetic_company", \.phoneticOrganizationName),
        ("company", \.organizationName), ("department", \.departmentName), ("job_title", \.jobTitle)]

    /// Returns false when nothing on the card itself was asked to change.
    private func edit(_ c: CNMutableContact, _ a: Args) throws -> Bool {
        let who = PersonName(c).full.isEmpty ? c.organizationName : PersonName(c).full
        var touched = false
        for (key, path) in Self.simple { if let v = try a.text(key), v != c[keyPath: path] { c[keyPath: path] = v; touched = true } }
        if let v = try a.flag("is_company") { c.contactType = v ? .organization : .person; touched = true }
        if let v = try a.text("birthday") { c.birthday = try CardList.date(v); touched = true }
        if let v = try a.text("hijri_birthday") { c.nonGregorianBirthday = try CardList.date(v, .islamicUmmAlQura); touched = true }
        if let v = try a.text("photo") {
            if v.isEmpty { c.imageData = nil } else {
                guard let data = Data(base64Encoded: v, options: .ignoreUnknownCharacters), NSImage(data: data) != nil else { throw Failure(tr("“photo” is not a base64 picture.")) }
                c.imageData = data
            }
            touched = true
        }
        for kind in CardList.allCases where try kind.edit(c, a, who: who) { touched = true }
        let left = [c.givenName, c.middleName, c.familyName, c.nickname, c.organizationName]
        if left.allSatisfy(\.isEmpty), c.phoneNumbers.isEmpty, c.emailAddresses.isEmpty { throw Failure(tr("The card “\(who)” cannot be left without a name, number and email.")) }
        return touched
    }

    private static let fields = simple.map(\.0) + ["is_company", "birthday", "hijri_birthday", "photo", "note"] + CardList.keys(["add", "set"])
    private func check(_ a: Args, _ more: [String]) throws {
        let known = Self.fields + more
        let extra = a.values.keys.filter { !known.contains($0) }.sorted()
        if !extra.isEmpty { throw Failure(tr("Unknown field: \(extra.joined(separator: ", ")). Available: \(known.joined(separator: ", "))")) }
    }

    private func create(_ a: Args) async throws -> Any {
        try a.only("contacts", "account")
        let home = try account(a.text("account"))
        let items = try a.objects("contacts")
        guard !items.isEmpty else { throw Failure(tr("“contacts” is required.")) }
        var plan: [Book.Edit] = []
        for item in items {
            try check(item, ["add_groups"])
            let c = CNMutableContact()
            guard try edit(c, item) else { throw Failure(tr("A card with no details.")) }
            plan.append(Book.Edit(card: c, touched: true, add: Set(try item.texts("add_groups").map { try group($0, in: home.id).id }), note: try item.text("note")))
        }
        _ = try await saving { await book.create(plan, in: home.id) }
        return ["created": plan.count, "contacts": fresh(plan.map(\.card.identifier))] as [String: Any]
    }

    private func update(_ a: Args) async throws -> Any {
        try a.only("updates")
        let updates = try a.objects("updates")
        guard !updates.isEmpty else { throw Failure(tr("“updates” is required.")) }
        // Everything is checked before anything is saved, so one wrong entry changes nothing.
        var targets: [(Person, Args)] = []
        for u in updates {
            try check(u, ["ids", "append_note", "add_groups", "remove_groups"] + CardList.keys(["remove", "replace", "relabel"]))
            for p in try people(u.texts("ids")) { targets.append((p, u)) }
        }
        guard Set(targets.map(\.0.id)).count == targets.count else { throw Failure(tr("The same card is in more than one update. Put its changes in one item.")) }
        let ids = targets.map(\.0.id), backend = book.backend
        let cards = try await Task.detached { try backend.fullCards(ids) }.value
        var plan: [Book.Edit] = []
        for ((p, u), old) in zip(targets, cards) {
            let c = old.mutableCopy() as! CNMutableContact
            let touched = try edit(c, u)
            let add = Set(try u.texts("add_groups").map { try group($0, in: p.accountID).id }).subtracting(p.groupIDs)
            let remove = Set(try u.texts("remove_groups").map { try group($0, in: p.accountID).id }).intersection(p.groupIDs)
            var note = try u.text("note")
            let had = note != nil || u.has("append_note") ? try backend.note(p.id) : ""
            if let more = try u.text("append_note"), !more.isEmpty {
                let base = note ?? had
                note = base.isEmpty ? more : base + "\n" + more
            }
            if note == had { note = nil }
            plan.append(Book.Edit(card: c, original: old, touched: touched, add: add, remove: remove, note: note, oldNote: had))
        }
        let real = plan.filter { $0.touched || !$0.add.isEmpty || !$0.remove.isEmpty || $0.note != nil }
        if !real.isEmpty { _ = try await saving { await book.update(real) } }
        return ["updated": real.count, "unchanged": plan.count - real.count, "contacts": fresh(Array(ids.prefix(50)))] as [String: Any]
    }

    private func renameCompany(_ a: Args) async throws -> Any {
        try a.only("from", "to")
        let from = try a.need("from"), to = try a.need("to")
        guard let company = book.companies.first(where: { $0.id == Normalize.text(from) }) else { throw Failure(tr("No company is named “\(from)”.")) }
        _ = try await saving { await book.renameCompany(company, to: to) }
        return ["renamed": company.name, "to": to, "contacts": company.count] as [String: Any]
    }

    private func group(_ tool: String, _ a: Args) async throws -> Any {
        switch tool {
        case "create_group":
            try a.only("name", "account", "ids")
            let name = try a.need("name"), home = try account(a.text("account"))
            guard !home.groups.contains(where: { Normalize.text($0.name) == Normalize.text(name) }) else { throw Failure(tr("The group “\(name)” already exists.")) }
            let members = a.has("ids") ? try people(a.texts("ids")) : []
            if let stranger = members.first(where: { $0.accountID != home.id }) { throw Failure(tr("“\(stranger.name)” is kept in another account, and a group takes only cards of its own account.")) }
            _ = try await saving { await book.createGroup(name, in: home.id, with: members) }
            return ["created": name, "account": home.name, "contacts": members.count] as [String: Any]
        case "rename_group":
            try a.only("group", "name")
            let g = try group(a.need("group")), name = try a.need("name")
            _ = try await saving { await book.renameGroup(g, to: name) }
            return ["renamed": g.name, "to": name]
        default:
            try a.only("group", "confirm")
            let g = try group(a.need("group"))
            let count = data.people.count { $0.groupIDs.contains(g.id) }
            guard try a.flag("confirm") == true else {
                return ["needs_confirmation": true, "would_delete_group": g.name, "contacts_kept": count] as [String: Any]
            }
            _ = try await saving { await book.deleteGroup(g) }
            return ["deleted_group": g.name, "contacts_kept": count] as [String: Any]
        }
    }

    private func field(_ raw: String) throws -> ValueField {
        guard let f = ValueField(rawValue: raw) else { throw Failure(tr("Unknown field “\(raw)”. Available: \(ValueField.allCases.map(\.rawValue).joined(separator: ", "))")) }
        return f
    }

    private func kind(_ raw: String) throws -> IssueKind {
        guard let k = IssueKind(rawValue: raw) else { throw Failure(tr("Unknown kind “\(raw)”. Available: \(IssueKind.allCases.map(\.rawValue).joined(separator: ", "))")) }
        return k
    }

    private func issues(_ a: Args) throws -> Any {
        try a.only("kind", "limit", "offset")
        let k = try a.text("kind").map(kind)
        let all = book.issues.filter { k == nil || $0.kind == k }
        let offset = try a.number("offset", 0, in: 0...1_000_000)
        let page = all.dropFirst(offset).prefix(try a.number("limit", 50, in: 1...500))
        var d: [String: Any] = ["total": all.count, "issues": page.map { i in
            var d: [String: Any] = ["kind": i.kind.rawValue, "title": i.kind.title, "contacts": i.people.map(brief), "can_fix": Doctor.canRepair(i)]
            if !i.value.isEmpty { d["value"] = i.shownValue }
            if Doctor.canRepair(i) { d["fix"] = Doctor.preview(i.kind, i.people[0]).map { ["before": $0.before, "after": $0.after] } }
            return d
        }]
        if offset + page.count < all.count { d["next_offset"] = offset + page.count }
        return d
    }

    private func fix(_ a: Args) async throws -> Any {
        try a.only("kind", "ids")
        let k = try kind(a.need("kind"))
        guard k.isSafe || k == .badEmail else { throw Failure(tr("This kind needs a decision. Use update_contacts, merge_contacts or delete_contacts.")) }
        var targets: [String: Person] = [:]
        for i in book.issues where i.kind == k && Doctor.canRepair(i) { targets[i.people[0].id] = i.people[0] }
        if a.has("ids") { let asked = Set(try people(a.texts("ids")).map(\.id)); targets = targets.filter { asked.contains($0.key) } }
        guard !targets.isEmpty else { return ["fixed": 0] }
        let list = targets.values.sorted { $0.name < $1.name }
        _ = try await saving { await book.repair(k, list) }
        return ["fixed": list.count, "contacts": fresh(list.prefix(50).map(\.id))] as [String: Any]
    }

    private func unify(_ a: Args) async throws -> Any {
        try a.only("ids", "all")
        let asked: [Person]
        if a.has("ids") { asked = try people(a.texts("ids")) }
        else if try a.flag("all") == true { asked = data.people }
        else { throw Failure(tr("Give “ids” or “all”.")) }
        let list = book.numbersToUnify(asked)
        if !list.isEmpty { _ = try await saving { await book.unifyNumbers(list) } }
        return ["updated": list.count]
    }

    private func merge(_ a: Args) async throws -> Any {
        try a.only("ids", "keep", "given", "middle", "family", "confirm")
        let list = try people(a.texts("ids"))
        guard list.count > 1 else { throw Failure(tr("Merging needs two cards or more.")) }
        let keep = try a.text("keep").map { try people([$0])[0] } ?? list.max { $0.richness < $1.richness }!
        guard list.contains(where: { $0.id == keep.id }) else { throw Failure(tr("The card that stays must be one of the merged cards.")) }
        var name = PersonName(keep.card)
        if a.has("given") || a.has("middle") || a.has("family") {
            name.given = try a.text("given") ?? ""; name.middle = try a.text("middle") ?? ""; name.family = try a.text("family") ?? ""
        }
        guard try a.flag("confirm") == true else {
            return ["needs_confirmation": true, "would_keep": brief(keep), "name_after": name.isEmpty ? keep.name : name.full,
                    "would_merge_into_it": list.filter { $0.id != keep.id }.map(brief)] as [String: Any]
        }
        _ = try await saving { _ = await book.merge(list, into: keep, name: name) }
        return ["merged": list.count, "contacts": fresh([keep.id])] as [String: Any]
    }

    private func delete(_ a: Args) async throws -> Any {
        try a.only("ids", "confirm")
        let list = try people(a.texts("ids"))
        guard try a.flag("confirm") == true else { return ["needs_confirmation": true, "would_delete": list.map(brief)] as [String: Any] }
        _ = try await saving { await book.delete(list, withNotes: true) }
        return ["deleted": list.map(\.name), "backup": tr("Kept in Contacty’s backups folder")] as [String: Any]
    }
}
