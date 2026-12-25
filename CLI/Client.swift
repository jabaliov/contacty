import Foundation

struct Trouble: Error { let text: String }

/// Sends one request to the running Contacty app and returns its answer. Opens the app when it is closed.
enum Client {
    private static var demo: Bool { ProcessInfo.processInfo.environment["CONTACTY_DEMO"] == "1" }
    private static var path: String {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return home + "/.contacty/" + (demo ? "demo.json" : "app.json")
    }

    /// The app's own language, written next to its address.
    static var language: String? {
        FileManager.default.contents(atPath: path).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["language"] as? String
    }

    /// Files are read and written here, since the app itself may only open what the user picks.
    static func call(_ tool: String, _ args: [String: Any]) throws -> Any {
        var args = try withFiles(args) as? [String: Any] ?? args
        guard tool == "get_picture", let path = args.removeValue(forKey: "save_to") as? String else { return try send(tool, args) }
        let file = URL(filePath: (path as NSString).expandingTildeInPath)
        guard !FileManager.default.fileExists(atPath: file.path) else { throw Trouble(text: tr("\(file.path) already exists. Choose another name.", "يوجد ملف بالاسم \(file.path). اختر اسمًا آخر.")) }
        args["full"] = true
        guard var d = try send(tool, args) as? [String: Any], let text = d.removeValue(forKey: "jpeg") as? String, let data = Data(base64Encoded: text) else {
            throw Trouble(text: tr("The picture did not arrive.", "لم تصل الصورة."))
        }
        do { try data.write(to: file, options: .withoutOverwriting) } catch { throw Trouble(text: tr("Could not save \(file.path): \(error.localizedDescription)", "تعذّر حفظ \(file.path): \(error.localizedDescription)")) }
        d["saved_to"] = file.path
        return d
    }

    /// Replaces photo_path and image_path, at any depth, with the picture itself.
    private static func withFiles(_ value: Any) throws -> Any {
        if let list = value as? [Any] { return try list.map(withFiles) }
        guard let d = value as? [String: Any] else { return value }
        var out: [String: Any] = [:]
        for (key, v) in d {
            guard let into = ["photo_path": "photo", "image_path": "image"][key], let path = v as? String else { out[key] = try withFiles(v); continue }
            guard d[into] == nil else { throw Trouble(text: tr("Choose \(key) or \(into), not both.", "اختر \(key) أو \(into)، لا كليهما.")) }
            guard let data = FileManager.default.contents(atPath: (path as NSString).expandingTildeInPath) else { throw Trouble(text: tr("Cannot read the picture \(path)", "لا أستطيع قراءة الصورة \(path)")) }
            out[into] = data.base64EncodedString()
        }
        return out
    }

    private static func send(_ tool: String, _ args: [String: Any]) throws -> Any {
        let request = try JSONSerialization.data(withJSONObject: ["tool": tool, "args": args])
        let (fd, key) = try connection()
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do { try file.write(contentsOf: key + request) } catch { throw Trouble(text: tr("The connection to Contacty was lost.", "انقطع الاتصال بتطبيق Contacty.")) }
        shutdown(fd, SHUT_WR)
        guard let data = try? file.readToEnd(), let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Trouble(text: tr("Contacty closed before answering. Check the card before trying again, because the change may have been saved.",
                                    "أُغلق Contacty قبل أن يجيب. راجع البطاقة قبل إعادة المحاولة، فقد يكون التعديل حُفظ."))
        }
        if let error = reply["error"] as? String { throw Trouble(text: error) }
        return reply["result"] ?? [:]
    }

    private static func connection() throws -> (Int32, Data) {
        if let link = connect() { return link }
        if demo { throw Trouble(text: tr("The sample copy is not open.", "نسخة التجربة غير مفتوحة.")) }
        let app = applicationPath
        let opener = Process()
        opener.executableURL = URL(filePath: "/usr/bin/open")
        opener.arguments = ["-g", "-a", app]
        opener.standardOutput = FileHandle.nullDevice; opener.standardError = FileHandle.nullDevice
        do { try opener.run() } catch { throw Trouble(text: tr("Could not open Contacty.", "تعذّر فتح Contacty.")) }
        opener.waitUntilExit()
        for _ in 0..<150 {
            if let link = connect() { return link }
            usleep(100_000)
        }
        throw Trouble(text: tr("Contacty does not answer. Open it, then turn on “Allow AI assistants and the command line” in Settings › AI and Command Line.",
                               "‏Contacty لا يستجيب. افتحه، ثم فعّل «السماح للمساعدات الذكية وسطر الأوامر» في الإعدادات ‹ الذكاء وسطر الأوامر."))
    }

    private static var applicationPath: String {
        var size: UInt32 = 4096
        var buffer = [CChar](repeating: 0, count: Int(size))
        if _NSGetExecutablePath(&buffer, &size) == 0 {
            let app = URL(filePath: String(cString: buffer)).resolvingSymlinksInPath()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            if app.pathExtension == "app" { return app.path }
        }
        return "/Applications/Contacty.app"
    }

    /// Reads where the app listens, and makes sure it is the app that answers there.
    private static func connect() -> (Int32, Data)? {
        guard let data = FileManager.default.contents(atPath: path), let card = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = card["port"] as? Int, let number = UInt16(exactly: port),
              let hello = card["hello"] as? String, let key = card["key"] as? String else { return nil }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = number.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        } == 0
        var wait = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var greeting = [UInt8](repeating: 0, count: hello.utf8.count)
        guard ok, recv(fd, &greeting, greeting.count, MSG_WAITALL) == greeting.count, greeting == Array(hello.utf8) else { close(fd); return nil }
        wait.tv_sec = 0 // The work itself may take as long as it needs.
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        return (fd, Data(key.utf8))
    }
}
