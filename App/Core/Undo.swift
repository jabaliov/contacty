import Contacts
import Foundation

extension Book {
    var nextUndo: History.Entry? { history.undo.last }
    var nextRedo: History.Entry? { history.redo.last }

    /// Takes back the last change, or repeats the last one taken back. A field changed since then, here or on the phone, keeps its newer value.
    @discardableResult func travel(back: Bool) async -> Bool {
        guard !busy else { return false }
        guard let entry = back ? nextUndo : nextRedo else {
            tell(back ? tr("There is nothing to undo.") : tr("There is nothing to redo."), failed: true)
            return false
        }
        let recorder = Recorder()
        var kept = Set<String>()
        let ok = await Self.$recorder.withValue(recorder) {
            await attempt { kept = try await revert(try history.deeds(entry), back ? tr("Undo") : tr("Redo")) }
        }
        let deeds = recorder.close()
        // After a failure the change stays where it was: trying again skips what is already back.
        guard ok else { return false }
        history.turn(entry, deeds, back: back)
        travels += 1
        posterVersion += 1
        if !kept.isEmpty { tell(tr("\(kept.count) cards were changed again since then, so their newer values stay.")) }
        return true
    }

    private func person(_ id: String) -> Person? {
        let id = history.current(id)
        return data.people.first { $0.id == id }
    }

    /// Takes the deeds back, last one first. Returns the cards that keep something newer.
    private func revert(_ deeds: [Deed], _ reason: String) async throws -> Set<String> {
        var rest = Array(deeds.reversed()), kept = Set<String>()
        while let first = rest.first {
            // One card can appear in one save only once.
            var ids = Set<String>()
            let part = Array(rest.prefix { $0.kind == first.kind && ids.insert($0.id + "|" + $0.group).inserted })
            rest.removeFirst(part.count)
            switch first {
            case .updated: kept.formUnion(try await restoreFields(part, reason))
            case .created: try await removeCreated(part, reason)
            case .deleted: try await bringBack(part)
            case .groupMade:
                for d in part { if let g = data.group(history.current(d.id)) { try await commit([.deleteGroup(id: g.id)]) } }
            case .groupRenamed:
                for case .groupRenamed(let id, let from, let to) in part {
                    if let g = data.group(history.current(id)), g.name == to { try await commit([.renameGroup(id: g.id, name: from)]) }
                }
            case .groupGone:
                for case .groupGone(let id, let name, let account) in part where data.group(history.current(id)) == nil {
                    let known = Set(data.account(account)?.groups.map(\.id) ?? [])
                    try await commit([.createGroup(name: name, accountID: account)])
                    guard let g = data.account(account)?.groups.first(where: { $0.name == name && !known.contains($0.id) }) else {
                        throw Failure(tr("The group was created but has not appeared yet. Try again in a moment to add the cards to it."))
                    }
                    history.move(id, to: g.id)
                }
            case .joined, .left:
                var changes: [Change] = []
                for d in part {
                    let group = history.current(d.group), joined = d.joins
                    guard let p = person(d.id), data.group(group) != nil, p.groupIDs.contains(group) == joined else { continue }
                    changes.append(joined ? .removeMember(p.card, groupID: group) : .addMember(p.card, groupID: group))
                }
                try await commit(changes)
            case .note:
                for case .note(let id, let before, let after) in part {
                    guard let p = person(id) else { continue }
                    let now = try backend.note(p.id)
                    if now == before { continue }
                    if now == after || now.isEmpty { try setNote(before, p.id, was: now) } else { kept.insert(p.id) }
                }
            case .poster: try await restorePosters(part)
            }
        }
        return kept
    }

    private func restoreFields(_ deeds: [Deed], _ reason: String) async throws -> Set<String> {
        let here = deeds.compactMap { d in person(d.id).map { (d, $0) } }, now = try await cards(here.map(\.1))
        var changes: [Change] = [], olds: [CNContact] = [], kept = Set<String>()
        for ((deed, _), card) in zip(here, now) {
            guard case .updated(_, let b, let a) = deed else { continue }
            let before = try CardPart.unpack(b), after = try CardPart.unpack(a), current = CardPart.open(card), target = CardPart.open(card)
            var touched = false
            for part in CardPart.all where !part.same(before, after) && !part.same(current, before) {
                // Something that vanished from the card is no newer value.
                if part.same(current, after) || part.lost(after, current) { part.copy(before, target); touched = true } else { kept.insert(card.identifier) }
            }
            if touched { changes.append(.update(target)); olds.append(card) }
        }
        try backup(olds, reason)
        try await commit(changes)
        return kept
    }

    private func removeCreated(_ deeds: [Deed], _ reason: String) async throws {
        let people = deeds.compactMap { person($0.id) }, old = try await cards(people)
        guard !people.isEmpty else { return }
        record(try await backupPosters(people.map(\.id), reason))
        try backup(old, reason)
        try await commit(old.map { .delete($0) })
        await clearPosters(people.map(\.id))
    }

    private func bringBack(_ deeds: [Deed]) async throws {
        var changes: [Change] = [], new: [(String, String)] = []
        for case .deleted(let id, let packed, let account) in deeds where person(id) == nil {
            guard data.account(account) != nil else { throw Failure(tr("The account that held this card is no longer on this Mac.")) }
            let card = CNMutableContact(), old = try CardPart.unpack(packed)
            for part in CardPart.all { part.copy(old, card) }
            changes.append(.create(card, accountID: account))
            new.append((id, card.identifier))
        }
        try await commit(changes)
        for (old, id) in new { history.move(old, to: id) }
    }

    private func restorePosters(_ deeds: [Deed]) async throws {
        guard backend.canUsePosters else { return }
        var sent: [Person] = []
        for case .poster(let id, let before) in deeds {
            guard let p = person(id) else { continue }
            let now = try await poster(p.id)
            if now?.data == before?.data { continue }
            if let before { try await put(before, on: p.id) } else {
                record([.poster(id: p.id, before: now)])
                await clearPosters([p.id])
            }
            sent.append(p)
        }
        if !sent.isEmpty { try await send(sent) }
    }
}
