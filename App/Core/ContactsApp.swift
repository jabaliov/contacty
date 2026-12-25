import Foundation

/// Apple keeps the notes field away from third-party apps. The Contacts app itself can read it,
/// so, with the person's permission, it is asked to. Nothing else goes through here.
enum ContactsApp {
    private static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @MainActor private static func run(_ body: String) throws -> NSAppleEventDescriptor {
        var error: NSDictionary?
        let source = "with timeout of 60 seconds\ntell application id \"com.apple.AddressBook\"\n\(body)\nend tell\nend timeout"
        guard let script = NSAppleScript(source: source) else { throw Failure(tr("Could not reach the Contacts app.")) }
        let result = script.executeAndReturnError(&error)
        if let error {
            let number = error[NSAppleScript.errorNumber] as? Int ?? 0
            if number == -1743 {
                throw Failure(tr("This card has notes that only the Contacts app can read. Allow Contacty to control it in System Settings › Privacy & Security › Automation. Nothing was deleted."))
            }
            throw Failure(tr("Could not reach the notes through the Contacts app (\(number))."))
        }
        return result
    }

    @MainActor static func note(_ id: String) throws -> String {
        try run("set n to note of person id \(quote(id))\nif n is missing value then return \"\"\nreturn n").stringValue ?? ""
    }

    /// An empty note is removed altogether.
    @MainActor static func setNote(_ note: String, _ id: String) throws {
        _ = try run("set note of person id \(quote(id)) to \(note.isEmpty ? "missing value" : quote(note))\nsave")
    }
}
