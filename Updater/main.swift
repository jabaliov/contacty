import CryptoKit
import Foundation
import Security

/// Asks GitHub for new versions and installs one when the person clicks Install. It runs outside the app's sandbox, so it is
/// kept small: it talks only to GitHub, knows nothing about contacts, and replaces only the app that it is inside.
final class Updater: NSObject, UpdateService, NSXPCListenerDelegate {
    private static let api = URL(string: "https://api.github.com/repos/jabaliov/contacty/releases/latest")!
    private static let id = "io.github.jabaliov.contacty"
    /// Contacty.app/Contents/XPCServices/ContactyUpdater.xpc
    private let app = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private struct Release: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: URL, digest: String? }
        let tag_name: String, assets: [Asset]
        var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: UpdateService.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    private static func newest() async throws -> Release {
        var request = URLRequest(url: api, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: request) else { throw UpdateProblem.offline }
        guard (response as? HTTPURLResponse)?.statusCode == 200, let release = try? JSONDecoder().decode(Release.self, from: data) else { throw UpdateProblem.noAnswer }
        return release
    }

    func latest(reply: @escaping (String?, String?) -> Void) {
        Task {
            do { reply(try await Self.newest().version, nil) }
            catch { reply(nil, (error as? UpdateProblem ?? .noAnswer).rawValue) }
        }
    }

    func install(_ version: String, reply: @escaping (String?) -> Void) {
        let app = app
        Task {
            do {
                let release = try await Self.newest()
                guard release.version == version, let asset = release.assets.first(where: { $0.name == "Contacty.zip" }),
                      asset.browser_download_url.scheme == "https", let digest = asset.digest, digest.hasPrefix("sha256:") else { throw UpdateProblem.notInstallable }
                guard let (zip, response) = try? await URLSession(configuration: .ephemeral).download(from: asset.browser_download_url),
                      (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateProblem.download }
                defer { try? FileManager.default.removeItem(at: zip) }
                try Self.replace(app, with: zip, digest: String(digest.dropFirst(7)), version: version)
                reply(nil)
            } catch { reply((error as? UpdateProblem ?? .replace).rawValue) }
        }
    }

    private static func replace(_ app: URL, with zip: URL, digest: String, version: String) throws {
        let files = FileManager.default
        let actual = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        guard actual == digest.lowercased() else { throw UpdateProblem.damaged }
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? files.removeItem(at: folder) }
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto"); unzip.arguments = ["-x", "-k", zip.path, folder.path]
        try unzip.run(); unzip.waitUntilExit()

        let new = folder.appending(path: "Contacty.app")
        func info(_ url: URL) -> (id: String?, version: Version?) {
            let plist = NSDictionary(contentsOf: url.appending(path: "Contents/Info.plist"))
            return (plist?["CFBundleIdentifier"] as? String, (plist?["CFBundleShortVersionString"] as? String).flatMap(Version.init))
        }
        let mine = info(app), theirs = info(new)
        guard unzip.terminationStatus == 0, mine.id == id, theirs.id == id, let was = mine.version, let now = theirs.version,
              now == Version(version), was < now else { throw UpdateProblem.invalid }
        guard sameSigner(new, as: app) else { throw UpdateProblem.signature }
        do { _ = try files.replaceItemAt(app, withItemAt: new) } catch { throw UpdateProblem.replace }
        // A new date makes macOS show the new icon.
        try? files.setAttributes([.modificationDate: Date.now], ofItemAtPath: app.path)
    }

    /// The new copy must satisfy the same requirement as the installed one, which names the signing certificate.
    private static func sameSigner(_ new: URL, as app: URL) -> Bool {
        var installed: SecStaticCode?, requirement: SecRequirement?, other: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &installed) == errSecSuccess, let installed,
              SecCodeCopyDesignatedRequirement(installed, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(new as CFURL, [], &other) == errSecSuccess, let other else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(other, flags, requirement) == errSecSuccess
    }

    func relaunchAfterQuit(reply: @escaping () -> Void) {
        guard let caller = NSXPCConnection.current()?.processIdentifier else { return reply() }
        // This helper ends together with the app, so the waiting is done by a process of its own session.
        // macOS can refuse to open an app just after it quit, so it tries a few times.
        let script = "i=0; while kill -0 \"$1\" 2>/dev/null && [ $i -lt 600 ]; do sleep 0.2; i=$((i+1)); done; for n in 1 2 3 4 5; do sleep 0.5; /usr/bin/open \"$2\" && exit 0; done"
        let arguments = ["/bin/sh", "-c", script, "sh", String(caller), app.path]
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var words: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
        var pid: pid_t = 0
        posix_spawn(&pid, "/bin/sh", nil, &attributes, &words, environ)
        words.forEach { free($0) }
        posix_spawnattr_destroy(&attributes)
        reply()
    }
}

let updater = Updater()
let listener = NSXPCListener.service()
listener.delegate = updater
listener.resume()
