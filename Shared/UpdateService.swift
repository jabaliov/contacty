import Foundation

/// The few things the app cannot do from inside its sandbox. A separate helper does them, and it has no access to contacts.
@objc protocol UpdateService {
    /// The newest version on GitHub, or a problem.
    func latest(reply: @escaping (String?, String?) -> Void)
    /// Downloads that version, checks it and puts it in place of the app. Replies with a problem, or nil.
    func install(_ version: String, reply: @escaping (String?) -> Void)
    /// Opens the app again once it has quit.
    func relaunchAfterQuit(reply: @escaping () -> Void)
}

/// Sent as text between the two processes; the app puts them into words.
enum UpdateProblem: String, Error {
    case offline, noAnswer, notInstallable, download, damaged, invalid, signature, replace
}

/// Compares "1.10.0" with "1.9".
struct Version: Comparable {
    let parts: [Int]
    init?(_ text: String) {
        let numbers = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard (1...4).contains(numbers.count), numbers.allSatisfy({ $0.map { $0 >= 0 } ?? false }) else { return nil }
        parts = numbers.compactMap { $0 } + Array(repeating: 0, count: 4 - numbers.count)
    }
    static func < (a: Version, b: Version) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
}
