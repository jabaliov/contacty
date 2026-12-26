import Foundation

func fail(_ text: String) -> Never {
    try? FileHandle.standardError.write(contentsOf: Data((tr("Error: ", "خطأ: ") + text + "\n").utf8))
    exit(1)
}

func pretty(_ value: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys, .fragmentsAllowed])
    return data.map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
}

/// One line per contact; anything else as indented JSON.
func show(_ value: Any, json: Bool) {
    guard !json, var d = value as? [String: Any], let list = d["contacts"] as? [[String: Any]], list.allSatisfy({ $0["phones"] is [String]? }) else {
        print(pretty(value)); return
    }
    for c in list {
        let rest = [c["company"] as? String, c["job_title"] as? String].compactMap { $0 } + (c["phones"] as? [String] ?? []) + (c["emails"] as? [String] ?? [])
        let groups = (c["groups"] as? [String]).map { ["[\($0.joined(separator: tr(", ", "، ")))]"] } ?? []
        print("\(c["id"] ?? "")  " + ([c["name"] as? String ?? ""] + rest + groups).joined(separator: " · "))
    }
    d["contacts"] = nil
    if !d.isEmpty { print(d.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "  ")) }
}

var words = Array(CommandLine.arguments.dropFirst())
guard let command = words.first, !["help", "-h", "--help"].contains(command) else { print(help); exit(0) }
words.removeFirst()
if command == "mcp" { Server.run(); exit(0) }
if ["version", "--version"].contains(command) { print("contacty \(Server.version)"); exit(0) }
if command == "tools" { print(pretty(Catalog.tools)); exit(0) }

// Everything after -- is plain text, so a value may start with a dash.
var plain: [String] = [], options: [(name: String, value: String?)] = []
let switches: Set = ["all", "ungrouped", "use-photo", "restore", "remove", "info", "with-note", "keep-existing", "delete-group"]
var json = false, yes = false
var i = 0
while i < words.count {
    let w = words[i]; i += 1
    if w == "--" { plain += words[i...]; break }
    guard w.hasPrefix("--") else { plain.append(w); continue }
    var name = String(w.dropFirst(2)), value: String?
    if let eq = name.firstIndex(of: "=") { value = String(name[name.index(after: eq)...]); name = String(name[..<eq]) }
    if name == "json" { json = true; continue }
    if name == "yes" { yes = true; continue }
    if value == nil, !switches.contains(name), !(command == "show" && name == "note") {
        guard i < words.count else { fail(tr("--\(name) needs a value.", "‏--\(name) يحتاج قيمة.")) }
        value = words[i]; i += 1
    }
    options.append((name, value))
}

func call(_ tool: String, _ args: [String: Any]) -> Any {
    do { return try Client.call(tool, args) } catch { fail((error as? Trouble)?.text ?? "\(error)") }
}

/// Shows what would happen, asks, then does it.
func confirmed(_ tool: String, _ args: [String: Any]) -> Any {
    var args = args
    if !yes {
        show(call(tool, args), json: false)
        guard isatty(STDIN_FILENO) == 1 else { fail(tr("Nothing changed. Add --yes to go ahead.", "لم يتغير شيء. أضف --yes للتأكيد.")) }
        print(tr("Go ahead? [y/N] ", "هل أتابع؟ [y/N] "), terminator: ""); fflush(stdout)
        guard let answer = readLine()?.lowercased(), ["y", "yes", "نعم"].contains(answer) else { print(tr("Nothing changed.", "لم يتغير شيء.")); exit(0) }
    }
    args["confirm"] = true
    return call(tool, args)
}

/// Options that map straight to one argument of the operation.
func simple(_ allowed: [String: String], lists: Set<String> = [], numbers: Set<String> = []) -> [String: Any] {
    var out: [String: Any] = [:]
    for o in options {
        guard let key = allowed[o.name] else { fail(tr("Unknown option --\(o.name). Try: contacty help", "خيار غير معروف --\(o.name). جرّب: contacty help")) }
        if lists.contains(key) { out[key] = (out[key] as? [String] ?? []) + [o.value ?? ""] }
        else if numbers.contains(key) { guard let n = Int(o.value ?? "") else { fail(tr("--\(o.name) needs a number.", "‏--\(o.name) يحتاج رقمًا.")) }; out[key] = n }
        else { out[key] = o.value ?? true }
    }
    return out
}

func fields() -> [String: Any] {
    let texts: Set = ["given", "middle", "family", "prefix", "suffix", "nickname", "previous-family", "phonetic-given", "phonetic-middle",
                      "phonetic-family", "phonetic-company", "company", "department", "job-title", "birthday", "hijri-birthday", "note", "append-note"]
    // Every list takes --add-X, --remove-X, --replace-X OLD=NEW and --relabel-X VALUE=LABEL.
    let kinds = ["phone": "phones", "email": "emails", "url": "urls", "related": "related", "social": "social", "messaging": "messaging", "date": "dates"]
    var lists = ["phone": "add_phones", "email": "add_emails", "url": "add_urls", "group": "add_groups", "add-group": "add_groups", "remove-group": "remove_groups"]
    var pairs: [String: (String, String, String)] = [:]
    for (one, many) in kinds {
        lists["add-\(one)"] = "add_\(many)"; lists["remove-\(one)"] = "remove_\(many)"
        pairs["replace-\(one)"] = ("replace_\(many)", "from", "to"); pairs["relabel-\(one)"] = ("relabel_\(many)", "value", "label")
    }
    var out: [String: Any] = [:]
    for o in options {
        let value = o.value ?? ""
        if texts.contains(o.name) { out[o.name.replacingOccurrences(of: "-", with: "_")] = value }
        else if let key = lists[o.name] { out[key] = (out[key] as? [String] ?? []) + [value] }
        else if let (key, left, right) = pairs[o.name] {
            let parts = value.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { fail(left == "from" ? tr("Write --\(o.name) as OLD=NEW", "‏--\(o.name) يُكتب: قديم=جديد") : tr("Write --\(o.name) as VALUE=LABEL", "‏--\(o.name) يُكتب: القيمة=التسمية")) }
            out[key] = (out[key] as? [[String: String]] ?? []) + [[left: parts[0], right: parts[1]]]
        } else if o.name == "photo" {
            if value.isEmpty { out["photo"] = ""; continue }
            guard let data = FileManager.default.contents(atPath: (value as NSString).expandingTildeInPath) else { fail(tr("Cannot read the picture \(value)", "لا أستطيع قراءة الصورة \(value)")) }
            out["photo"] = data.base64EncodedString()
        } else if o.name == "is-company" {
            guard ["yes", "no"].contains(value) else { fail(tr("--is-company is yes or no.", "‏--is-company يقبل yes أو no.")) }
            out["is_company"] = value == "yes"
        } else { fail(tr("Unknown option --\(o.name). Try: contacty help", "خيار غير معروف --\(o.name). جرّب: contacty help")) }
    }
    return out
}

func need(_ count: Int, _ usage: String) { if plain.count != count { fail(tr("Usage", "الاستخدام") + ": contacty \(usage)") } }

let result: Any
switch command {
case "overview": need(0, "overview"); result = call("overview", simple([:]))
case "search":
    var a = simple(["group": "group", "company": "company", "account": "account", "prefix": "prefix", "suffix": "suffix", "phone-code": "phone_code", "city": "city", "region": "region", "country": "country", "job": "job", "department": "department", "filter": "filters", "ungrouped": "ungrouped", "limit": "limit", "offset": "offset"],
                   lists: ["filters"], numbers: ["limit", "offset"])
    if !plain.isEmpty { a["query"] = plain.joined(separator: " ") }
    result = call("search_contacts", a)
case "show": result = call("get_contacts", simple(["note": "include_note"]).merging(["ids": plain]) { $1 })
case "add":
    need(0, "add --given … --phone …")
    let account = options.last { $0.name == "account" }?.value
    options.removeAll { $0.name == "account" }
    var a: [String: Any] = ["contacts": [fields()]]
    a["account"] = account
    result = call("create_contacts", a)
case "edit": result = call("update_contacts", ["updates": [fields().merging(["ids": plain]) { $1 }]])
case "photo", "poster":
    let save = options.last { $0.name == "save" }?.value
    if command == "photo" || save != nil {
        need(1, "\(command) ID --save picture.jpg")
        guard let save, options.count == 1 else { fail(tr("Usage", "الاستخدام") + ": contacty \(command) ID --save picture.jpg") }
        result = call("get_picture", ["id": plain[0], "kind": command, "save_to": save]); break
    }
    var a: [String: Any] = ["ids": plain], actions: [String] = []
    for o in options {
        switch o.name {
        case "image": a["image_path"] = o.value ?? ""; actions.append("set")
        case "use-photo": a["use_photo"] = true; actions.append("set")
        case "with-note": a["include_note"] = true
        case "restore", "remove", "info": actions.append(o.name)
        case "zoom", "x", "y":
            guard let n = Double(o.value ?? "") else { fail(tr("--\(o.name) needs a number.", "‏--\(o.name) يحتاج رقمًا.")) }
            a[o.name] = n
        default: fail(tr("Unknown option --\(o.name). Try: contacty help", "خيار غير معروف --\(o.name). جرّب: contacty help"))
        }
    }
    guard !plain.isEmpty, actions.count == 1 else { fail(tr("Usage: contacty poster ID… with one of: --save --image --use-photo --info --restore --remove", "الاستخدام: contacty poster ID… مع واحد من: --save --image --use-photo --info --restore --remove")) }
    a["action"] = actions[0]
    result = actions[0] == "remove" ? confirmed("set_poster", a) : call("set_poster", a)
case "delete": _ = simple([:]); result = confirmed("delete_contacts", ["ids": plain])
case "merge": result = confirmed("merge_contacts", simple(["keep": "keep", "given": "given", "middle": "middle", "family": "family"]).merging(["ids": plain]) { $1 })
case "companies": result = call("list_companies", simple([:]).merging(plain.isEmpty ? [:] : ["query": plain.joined(separator: " ")]) { $1 })
case "rename-company": need(2, "rename-company OLD NEW"); _ = simple([:]); result = call("rename_company", ["from": plain[0], "to": plain[1]])
case "values":
    guard let f = plain.first, plain.count <= 2 else { fail(tr("Usage", "الاستخدام") + ": contacty values FIELD [TEXT]") }
    _ = simple([:])
    result = call("list_values", plain.count == 2 ? ["field": f, "query": plain[1]] : ["field": f])
case "rename-value": need(3, "rename-value FIELD OLD NEW"); _ = simple([:]); result = call("rename_value", ["field": plain[0], "from": plain[1], "to": plain[2]])
case "company-by-email":
    result = confirmed("set_company_by_email", simple(["company": "company", "keep-existing": "keep_existing"]).merging(["domains": plain]) { $1 })
case "phone-beginning": result = confirmed("replace_phone_beginning", simple(["to": "to"]).merging(["from": plain]) { $1 })
case "value-to-group": need(2, "value-to-group FIELD VALUE"); result = call("value_to_group", simple(["group": "group"]).merging(["field": plain[0], "value": plain[1]]) { $1 })
case "group-to-value":
    need(2, "group-to-value GROUP FIELD")
    result = confirmed("group_to_value", simple(["value": "value", "keep-existing": "keep_existing", "delete-group": "delete_group"]).merging(["group": plain[0], "field": plain[1]]) { $1 })
case "group-add":
    guard let name = plain.first else { fail(tr("Usage", "الاستخدام") + ": contacty group-add NAME [ID…]") }
    result = call("create_group", simple(["account": "account"]).merging(["name": name, "ids": Array(plain.dropFirst())].filter { ($0.value as? [String])?.isEmpty != true }) { $1 })
case "group-rename": need(2, "group-rename OLD NEW"); _ = simple([:]); result = call("rename_group", ["group": plain[0], "name": plain[1]])
case "group-delete": need(1, "group-delete NAME"); _ = simple([:]); result = confirmed("delete_group", ["group": plain[0]])
case "issues":
    var a = simple(["limit": "limit", "offset": "offset"], numbers: ["limit", "offset"])
    if let k = plain.first { a["kind"] = k }
    result = call("find_issues", a)
case "fix":
    guard let k = plain.first else { fail(tr("Usage", "الاستخدام") + ": contacty fix KIND [ID…]") }
    _ = simple([:])
    result = call("fix_issues", plain.count > 1 ? ["kind": k, "ids": Array(plain.dropFirst())] : ["kind": k])
case "unify-numbers": result = call("unify_numbers", simple(["all": "all"]).merging(plain.isEmpty ? [:] : ["ids": plain]) { $1 })
case "changes": need(0, "changes [--limit N]"); result = call("list_changes", simple(["limit": "limit"], numbers: ["limit"]))
case "undo", "redo": need(0, command); _ = simple([:]); result = confirmed(command, [:])
case "call":
    guard let tool = plain.first, plain.count <= 2 else { fail(tr("Usage", "الاستخدام") + ": contacty call TOOL '{…}'") }
    let raw = plain.count < 2 ? Data("{}".utf8) : plain[1] == "-" ? FileHandle.standardInput.readDataToEndOfFile() : Data(plain[1].utf8)
    guard let args = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else { fail(tr("The input is not valid JSON.", "المدخلات ليست JSON صحيحًا.")) }
    result = call(tool, args)
    json = true
default: fail(tr("Unknown command “\(command)”. Try: contacty help", "أمر غير معروف «\(command)». جرّب: contacty help"))
}
show(result, json: json)
