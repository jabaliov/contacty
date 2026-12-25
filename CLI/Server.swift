import Foundation

/// Model Context Protocol over standard input and output, one JSON message per line.
enum Server {
    private static let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    static func run() {
        while let line = readLine() {
            if line.allSatisfy(\.isWhitespace) { continue }
            guard let any = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else { send(failure(NSNull(), -32700, "Parse error")); continue }
            guard let message = any as? [String: Any] else { send(failure(NSNull(), -32600, "Invalid request")); continue }
            // Notifications carry no id and get no answer.
            guard let id = message["id"], let method = message["method"] as? String else { continue }
            send(answer(id, method, message["params"] as? [String: Any] ?? [:]))
        }
    }

    private static func answer(_ id: Any, _ method: String, _ params: [String: Any]) -> [String: Any] {
        func result(_ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": r] }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String ?? ""
            return result(["protocolVersion": versions.contains(asked) ? asked : versions[0], "capabilities": ["tools": [:] as [String: Any]],
                           "serverInfo": ["name": "contacty", "title": "Contacty", "version": version], "instructions": Catalog.instructions])
        case "ping": return result([:])
        case "tools/list": return result(["tools": Catalog.tools])
        case "tools/call":
            guard let name = params["name"] as? String, Catalog.tools.contains(where: { $0["name"] as? String == name }) else {
                return failure(id, -32602, "Unknown tool")
            }
            do {
                let value = try Client.call(name, params["arguments"] as? [String: Any] ?? [:])
                if var d = value as? [String: Any], let picture = d.removeValue(forKey: "jpeg") as? String {
                    return result(["content": [["type": "image", "data": picture, "mimeType": "image/jpeg"], ["type": "text", "text": text(d)]]])
                }
                return result(["content": [["type": "text", "text": text(value)]]])
            } catch {
                return result(["content": [["type": "text", "text": (error as? Trouble)?.text ?? "\(error)"]], "isError": true])
            }
        default: return failure(id, -32601, "Method not found")
        }
    }

    private static func failure(_ id: Any, _ code: Int, _ text: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": text] as [String: Any]]
    }
    private static func text(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes, .sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
    private static func send(_ message: [String: Any]) {
        try? FileHandle.standardOutput.write(contentsOf: Data((text(message) + "\n").utf8))
    }
}
