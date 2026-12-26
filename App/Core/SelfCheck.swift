import Contacts
import OSLog

/// `--selfcheck`: proves that saving really reaches the contacts database.
/// It only ever touches the cards and the group it creates itself, and removes them at the end.
@MainActor enum SelfCheck {
    private static let log = Logger(subsystem: "io.github.jabaliov.contacty", category: "selfcheck")

    static func run(_ book: Book) async {
        let tag = "ZZ-Contacty-Test-" + UUID().uuidString.prefix(6)
        let before = (people: book.data.people.count, groups: book.data.accounts.flatMap(\.groups).count)
        var failures = 0
        let clock = ContinuousClock()
        func check(_ name: String, _ ok: Bool) {
            if !ok { failures += 1 }
            log.notice("\(ok ? "PASS" : "FAIL", privacy: .public) \(name, privacy: .public) \(ok ? "" : book.message ?? "", privacy: .public)")
        }
        /// Asks the database itself, not the window, and allows for the moments it takes to settle.
        func stored(_ name: String, _ test: (Snapshot) -> Bool) async {
            let start = clock.now
            let backend = book.backend
            var ok = false
            while !ok, start.duration(to: clock.now) < .seconds(60) {
                if let s = try? await Task.detached(operation: { try backend.load() }).value { ok = test(s) }
                if !ok { try? await Task.sleep(for: .seconds(1)) }
            }
            check("stored: \(name) (\(start.duration(to: clock.now)))", ok)
        }
        func mine() -> [Person] { book.data.people.filter { $0.card.givenName.hasPrefix(tag) } }
        let account = book.homeAccountID
        log.notice("account \(book.data.account(account)?.isLocal == true ? "local" : "synced", privacy: .public)")

        let time = await clock.measure { await book.reload() }
        log.notice("load \(time.description, privacy: .public)")

        for (kind, list) in Dictionary(grouping: book.issues, by: \.kind) {
            log.notice("issues \(kind.rawValue, privacy: .public) \(list.count)")
        }
        await book.createGroup(tag, in: account)
        let group = book.data.account(account)?.groups.first { $0.name == tag }
        check("create group", group != nil)

        for (i, phone) in ["0500000001", "0500000002"].enumerated() {
            var d = Draft(accountID: account, groups: i == 0 ? Set([group?.id].compactMap { $0 }) : [])
            d.given = tag; d.phones[0].value = phone
            check("create card \(i + 1)", await book.save(d, editing: nil) != nil)
        }
        for p in mine() {
            let note = "ملاحظة \(p.phoneKeys[0]) \"اختبار\"\nسطر ثان"
            do { try book.backend.setNote(note, p.id); check("set note", try book.backend.note(p.id) == note) }
            catch { book.message = error.localizedDescription; check("set note", false) }
        }
        try? await Task.sleep(for: .seconds(3))
        let first = mine().first { $0.phoneKeys.contains("0500000001") }
        check("read back", mine().count == 2)
        check("card in group", group.map { first?.groupIDs.contains($0.id) == true } ?? false)

        if let first, let full = try? book.backend.fullCard(first.id) {
            var d = Draft(card: full, person: first)
            d.organization = "Contacty Check"; d.hasBirthday = true; d.birthdayHasYear = false
            let saved = await book.save(d, editing: first)
            let now = try? book.backend.fullCard(first.id)
            check("edit card", saved != nil && now?.organizationName == "Contacty Check" && now?.birthday?.month != nil)
        }
        if let group, let second = mine().first(where: { !$0.groupIDs.contains(group.id) }) {
            await book.add([second], to: group)
            check("add to group", book.data.people(in: .group(group.id)).count == 2)
            await book.remove([second], from: group)
            check("remove from group", book.data.people(in: .group(group.id)).count == 1)
            await stored("remove from group") { $0.people(in: .group(group.id)).count == 1 }
            await book.renameGroup(group, to: tag + "-2")
            check("rename group", book.data.group(group.id)?.name == tag + "-2")
        }
        await book.unifyNumbers(mine())
        check("unify numbers", mine().allSatisfy { $0.card.phoneNumbers.allSatisfy { $0.value.stringValue.hasPrefix("+966") } })
        await stored("edits") { s in
            let cards = s.people.filter { $0.card.givenName.hasPrefix(tag) }
            return cards.count == 2 && cards.contains { $0.organization == "Contacty Check" && $0.phoneKeys == ["966500000001"] }
        }
        if let company = book.companies.first(where: { $0.name == "Contacty Check" }) {
            book.message = nil
            await book.renameCompany(company, to: "Contacty Check")
            check("rename company to same name", book.message == nil)
            await book.renameCompany(company, to: tag)
            check("rename company", mine().contains { $0.organization == tag })
            await stored("rename company") { $0.people.contains { $0.card.givenName.hasPrefix(tag) && $0.organization == tag } }
            if let renamed = book.companies.first(where: { $0.name == tag }) { await book.removeCompany(renamed) }
            check("remove company", mine().count == 2 && mine().allSatisfy { $0.organization.isEmpty })
            await stored("remove company") { s in
                let cards = s.people.filter { $0.card.givenName.hasPrefix(tag) }
                return cards.count == 2 && cards.allSatisfy { $0.organization.isEmpty }
            }
        } else { check("rename company", false) }
        if mine().count == 2, let full = try? book.backend.fullCard(mine()[0].id) {
            let p = mine()[0], other = mine()[1]
            let number = p.card.phoneNumbers[0].value.stringValue
            var d = Draft(card: full, person: p)
            d.phones.append(Field(label: CNLabelHome, value: "0" + number.dropFirst(4)))
            _ = await book.save(d, editing: p)
            check("find repeated number", book.issues.contains { $0.kind == .repeated && $0.people[0].id == p.id })
            await book.repair(.repeated, mine().filter { $0.id == p.id })
            check("repair repeated number", mine().first { $0.id == p.id }?.card.phoneNumbers.map(\.value.stringValue) == [number])

            if let card = try? book.backend.fullCard(other.id) {
                var o = Draft(card: card, person: other)
                o.phones.append(Field(label: CNLabelHome, value: number))
                _ = await book.save(o, editing: other)
            }
            let shared = book.issues.first { $0.kind == .samePhone && $0.people.contains { $0.id == p.id } }
            check("find shared number", shared != nil)
            if let shared, shared.people.allSatisfy({ $0.card.givenName.hasPrefix(tag) }), let owner = shared.people.first(where: { $0.id == p.id }) {
                await book.detach(shared, owner: owner)
                await stored("detach shared number") { s in
                    let cards = s.people.filter { $0.card.givenName.hasPrefix(tag) }
                    return cards.count == 2 && cards.allSatisfy { $0.card.phoneNumbers.count == 1 }
                }
            } else { check("detach shared number", false) }
            await book.markAsCompany(other)
            check("mark as company", (try? book.backend.fullCard(other.id))?.contactType == .organization)
        }
        let pair = mine()
        if pair.count == 2, let keep = pair.first {
            check("notes survived edits", pair.allSatisfy { (try? book.backend.note($0.id))?.contains("سطر ثان") == true })
            var name = PersonName(given: String(tag)); name.family = "مدموج"
            let merged = await book.merge(pair, into: keep, name: name)
            check("merge", merged && mine().count == 1 && mine().first?.card.phoneNumbers.count == 2
                  && mine().first?.card.familyName == "مدموج" && mine().first?.card.birthday != nil)
            let note = (try? book.backend.note(keep.id)) ?? ""
            check("both notes kept", note.contains("0500000001") && note.contains("0500000002"))
            await stored("merge") { s in
                let cards = s.people.filter { $0.card.givenName.hasPrefix(tag) }
                return cards.count == 1 && cards[0].phoneKeys.count == 2 && cards[0].card.familyName == "مدموج"
            }
        } else { check("merge", false) }

        // Every field of the edit screen, the note included, on a card of its own.
        var all = Draft(accountID: account)
        all.given = tag + "-all"; all.family = "كاملة"; all.suffix = "المؤسس"; all.previousFamily = "السابق"
        all.phoneticGiven = "Test"; all.phoneticOrganization = "Check"; all.organization = tag + "-co"
        all.phones[0].value = "0500000003"
        all.relations = [Field(label: CNLabelContactRelationBrother, value: "فيصل")]
        all.dates = [DateField(label: CNLabelDateAnniversary, date: Date(timeIntervalSince1970: 1_434_758_400), hasYear: true)]
        all.social = [AccountField(service: CNSocialProfileServiceLinkedIn, user: "contacty-check")]
        all.messaging = [AccountField(service: "Telegram", user: "contacty_check")]
        all.hasHijri = true
        all.hijri = Draft.hijriCalendar.date(from: DateComponents(year: 1410, month: 9, day: 1)) ?? .now
        all.note = "ملاحظة كل الخانات"
        if let id = await book.save(all, editing: nil), let p = book.data.people.first(where: { $0.id == id }),
           let card = try? book.backend.fullCard(id) {
            check("all fields saved", card.nameSuffix == "المؤسس" && card.previousFamilyName == "السابق"
                  && card.phoneticGivenName == "Test" && card.phoneticOrganizationName == "Check"
                  && card.contactRelations.first?.value.name == "فيصل" && card.dates.first?.value.year == 2015
                  && card.socialProfiles.first?.value.username == "contacty-check"
                  && card.instantMessageAddresses.first?.value.username == "contacty_check"
                  && card.nonGregorianBirthday?.month == 9)
            check("note saved", (try? book.backend.note(id)) == "ملاحظة كل الخانات")
            var d = Draft(card: card, person: p)
            d.readNote(id, book.backend)
            let untouched = card.mutableCopy() as! CNMutableContact
            d.apply(to: untouched)
            check("reading and saving unchanged keeps all", untouched.contactRelations.count == 1 && untouched.dates.count == 1
                  && untouched.socialProfiles.count == 1 && untouched.nonGregorianBirthday != nil && !d.noteChanged)
            d.job = d.suffix; d.suffix = ""
            d.relations.append(Field(label: CNLabelContactRelationFather, value: "محمد"))
            d.messaging[0].user = "contacty_check2"; d.dates = []; d.hasHijri = false
            d.note = "ملاحظة معدلة"
            _ = await book.save(d, editing: p)
            let after = try? book.backend.fullCard(id)
            check("all fields edited", after?.nameSuffix == "" && after?.jobTitle == "المؤسس"
                  && after?.contactRelations.map(\.value.name) == ["فيصل", "محمد"]
                  && after?.instantMessageAddresses.first?.value.username == "contacty_check2"
                  && after?.dates.isEmpty == true && after?.nonGregorianBirthday == nil
                  && after?.socialProfiles.count == 1 && after?.previousFamilyName == "السابق")
            check("note edited", (try? book.backend.note(id)) == "ملاحظة معدلة")
            if let p = book.data.people.first(where: { $0.id == id }) {
                await book.bulkEdit([p], [.city: "الطائف", .region: "مكة", .country: "السعودية", .department: "القسم"])
                let b = try? book.backend.fullCard(id)
                check("edit fields of many", b?.postalAddresses.first?.value.city == "الطائف" && b?.postalAddresses.first?.value.state == "مكة"
                      && b?.departmentName == "القسم" && b?.jobTitle == "المؤسس")
            }
            if let p = book.data.people.first(where: { $0.id == id }) {
                await book.place([p], company: tag + "-co", department: "قسم آخر", job: "مسمى")
                let b = try? book.backend.fullCard(id)
                check("drop on job title", b?.departmentName == "قسم آخر" && b?.jobTitle == "مسمى" && b?.postalAddresses.count == 1)
            }
            await stored("all fields") { s in s.people.contains { $0.id == id && $0.card.jobTitle == "مسمى" } }
        } else { check("all fields saved", false) }

        await crowd(book, tag, account, check)

        if !mine().isEmpty { await book.delete(mine()) }
        check("delete card", mine().isEmpty)
        if let group { await book.deleteGroup(group) }
        check("delete group", group.map { book.data.group($0.id) == nil } ?? false)
        await stored("nothing left behind") { s in
            !s.people.contains { $0.card.givenName.hasPrefix(tag) } && !s.accounts.flatMap(\.groups).contains { $0.name.hasPrefix(tag) }
        }
        await book.reload()
        check("nothing left behind", book.data.people.count == before.people
              && book.data.accounts.flatMap(\.groups).count == before.groups)
        log.notice("DONE failures=\(failures, privacy: .public)")
        book.message = failures == 0 ? "Self check passed." : "Self check: \(failures) steps failed."
    }

    /// Saves many cards at once while the list is being read over and over, which once took numbers off their cards.
    /// Then takes the changes back. `--crowd 32` makes it larger.
    private static func crowd(_ book: Book, _ tag: String, _ account: String, _ check: @MainActor (String, Bool) -> Void) async {
        let count = Launch.value("--crowd").flatMap(Int.init) ?? 4, rounds = count > 4 ? 12 : 2, backend = book.backend
        func number(_ i: Int) -> String { "05000010" + String(format: "%02d", i) }
        await book.create((0..<count).map { i in
            let c = CNMutableContact()
            (c.givenName, c.familyName, c.organizationName) = (tag + "-crowd", String(i), tag + "-0")
            c.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: number(i)))]
            c.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: "\(i)@example.com" as NSString)]
            return Book.Edit(card: c, touched: true)
        }, in: account)
        func people() -> [Person] { book.data.people.filter { $0.card.givenName == tag + "-crowd" } }
        /// Straight from the database: cards that still hold their number and email, and the companies on them.
        func stored() -> (whole: Int, companies: Set<String>) {
            guard let cards = try? backend.fullCards(people().map(\.id)) else { return (0, []) }
            return (cards.count { $0.phoneNumbers.map(\.value.stringValue) == [number(Int($0.familyName) ?? -1)] && $0.emailAddresses.count == 1 }, Set(cards.map(\.organizationName)))
        }
        check("crowd: create", people().count == count && stored().whole == count)
        for p in people().prefix(4) { try? backend.setNote("ملاحظة", p.id) }

        let reader = Task.detached { var n = 0; while !Task.isCancelled { _ = try? backend.load(); n += 1 }; return n }
        for round in 1...rounds {
            await book.setCompany("\(tag)-\(round)", for: people())
            let now = stored()
            check("crowd: save \(round) kept \(now.whole) of \(count)", now.whole == count && now.companies == ["\(tag)-\(round)"])
        }
        reader.cancel()
        let reads = await reader.value
        log.notice("crowd: the list was read \(reads) times meanwhile")
        await book.travel(back: true)
        check("crowd: undo", stored().companies == ["\(tag)-\(rounds - 1)"] && stored().whole == count)
        await book.travel(back: false)
        check("crowd: redo", stored().companies == ["\(tag)-\(rounds)"] && stored().whole == count)
        check("crowd: notes stay", people().count { (try? backend.note($0.id)) == "ملاحظة" } == min(4, count))
        await book.delete(people(), withNotes: true)
        check("crowd: delete", people().isEmpty)
        await book.travel(back: true)
        check("crowd: undo a deletion", people().count == count && stored().whole == count && people().count { (try? backend.note($0.id)) == "ملاحظة" } == min(4, count))
        // Out of the way of the checks that come after this.
        await book.delete(people())
    }
}
