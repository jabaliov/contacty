import AppKit
import Observation

/// What the app knows about new versions. The work is done by the ContactyUpdater helper (Updater/main.swift),
/// so the app itself never connects to the internet.
@MainActor @Observable final class Updates {
    enum State: Equatable { case idle, checking, upToDate, available(String), installing, failed(String) }

    static let project = URL(string: "https://github.com/jabaliov/contacty")!
    static let page = project.appending(path: "releases/latest")
    static let issues = project.appending(path: "issues/new/choose")
    static let developer = URL(string: "https://github.com/jabaliov")!
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private(set) var state = State.idle
    /// The version to ask about in the main window. Each version is asked about once; the sidebar keeps showing it.
    var offer: String?
    var automatic = UserDefaults.standard.object(forKey: "checkForUpdates") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "checkForUpdates") }
    }

    init() {
        // Sample data only: shows how a waiting update looks.
        if Launch.demo {
            if let version = Launch.value("--update") { state = .available(version); if !CommandLine.arguments.contains("--no-offer") { offer = version } }
            if CommandLine.arguments.contains("--update-failed") { state = .failed(Self.explain(UpdateProblem.download.rawValue)) }
        } else if !Launch.testing, let known = Self.waiting(UserDefaults.standard.string(forKey: "waitingUpdate"), current: Self.current) {
            state = .available(known)   // found on an earlier day and not installed yet
        }
    }

    /// The remembered version, unless this copy already has it.
    nonisolated static func waiting(_ known: String?, current: String) -> String? {
        guard let known, let new = Version(known), let mine = Version(current), mine < new else { return nil }
        return known
    }

    /// Once a day at most, and without a word when there is nothing new.
    func checkDaily() async {
        guard automatic, !Launch.demo, !Launch.testing else { return }
        while !Task.isCancelled {
            let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
            if abs(last.timeIntervalSinceNow) > 86_400 { await check(quietly: true) }
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    func check(quietly: Bool = false) async {
        guard state != .checking, state != .installing else { return }
        if !quietly { state = .checking }
        let (version, problem) = await ask { service, done in service.latest { done(($0, $1)) } } ?? (nil, UpdateProblem.noAnswer.rawValue)
        if let version, let new = Version(version), let mine = Version(Self.current) {
            UserDefaults.standard.set(Date.now, forKey: "lastUpdateCheck")
            let store = UserDefaults.standard
            if mine < new {
                state = .available(version)
                store.set(version, forKey: "waitingUpdate")
                if quietly, store.string(forKey: "offeredUpdate") != version { offer = version }
                store.set(version, forKey: "offeredUpdate")
            } else {
                state = quietly ? .idle : .upToDate
                store.removeObject(forKey: "waitingUpdate")
            }
        } else if !quietly { state = .failed(Self.explain(problem)) }
    }

    func install() async {
        guard case .available(let version) = state, !Launch.demo else { return }
        state = .installing
        let problem = await ask { service, done in service.install(version) { done($0) } } ?? UpdateProblem.replace.rawValue
        if let problem { state = .failed(Self.explain(problem)) } else { await Self.relaunch() }
    }

    /// Edits are saved before the app quits.
    static func relaunch() async {
        let ready: Bool? = await call { service, done in service.relaunchAfterQuit { done(true) } }
        // From the run loop, not from this task: quitting waits for edits to be saved, and that work also needs the main actor.
        if ready == true { RunLoop.main.perform { MainActor.assumeIsolated { NSApp.terminate(nil) } } }
    }

    private static func explain(_ problem: String?) -> String {
        switch problem.flatMap(UpdateProblem.init) {
        case .offline: tr("Contacty could not reach GitHub. Check your internet connection.")
        case .noAnswer, nil: tr("GitHub did not answer. Try again later.")
        case .notInstallable: tr("This version cannot be installed from here. Download it from GitHub.")
        case .download: tr("The download did not finish. Try again.")
        case .damaged: tr("The download is damaged, so it was not installed.")
        case .invalid: tr("The download is not a valid copy of Contacty, so it was not installed.")
        case .signature: tr("The download has a different signature, so it was not installed.")
        case .replace: tr("The app could not be replaced. Download the new version from GitHub.")
        }
    }

    private func ask<T: Sendable>(_ work: @escaping (any UpdateService, @escaping (T) -> Void) -> Void) async -> T? { await Self.call(work) }

    /// One question to the helper. nil when it cannot be reached.
    private static func call<T: Sendable>(_ work: @escaping (any UpdateService, @escaping (T) -> Void) -> Void) async -> T? {
        let link = NSXPCConnection(serviceName: "io.github.jabaliov.contacty.updater")
        link.remoteObjectInterface = NSXPCInterface(with: UpdateService.self)
        defer { link.invalidate() }
        return await withCheckedContinuation { waiting in
            let once = Once(waiting)
            link.interruptionHandler = { once.finish(nil) }
            link.invalidationHandler = { once.finish(nil) }
            link.resume()
            guard let service = link.remoteObjectProxyWithErrorHandler({ _ in once.finish(nil) }) as? any UpdateService else { return once.finish(nil) }
            work(service) { once.finish($0) }
        }
    }

    /// The answer, an error and the end of the connection may all arrive; only the first counts.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private var waiting: CheckedContinuation<T?, Never>?
        private let lock = NSLock()
        init(_ waiting: CheckedContinuation<T?, Never>) { self.waiting = waiting }
        func finish(_ value: T?) {
            let mine = lock.withLock { let w = waiting; waiting = nil; return w }
            mine?.resume(returning: value)
        }
    }
}
