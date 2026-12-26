import Contacts
import SwiftUI
import XCTest
@testable import Contacty

@MainActor final class ContactyTests: XCTestCase {
    var folder: URL!
    var book: Book!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "tests-\(ProcessInfo.processInfo.processIdentifier)"
        UserDefaults(suiteName: suite)!.removePersistentDomain(forName: suite)
        book = Book(DemoBackend(), backupFolder: folder, defaults: UserDefaults(suiteName: suite)!)
        await book.start()
    }
    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: "tests-\(ProcessInfo.processInfo.processIdentifier)")
    }

    func find(_ q: String) -> [Person] { book.data.people(in: .all, query: q) }
    var work: GroupInfo { book.data.group("g2")! }

    func testSearchFoldsArabicAndNumbers() {
        XCTAssertEqual(find("احمد").count, 2)
        XCTAssertEqual(find("ساره").first?.card.givenName, "سارة")
        XCTAssertEqual(find("٠٥٥٠٠٠٠٠٠٣").first?.card.givenName, "خالد")
        XCTAssertEqual(find("0550000001").count, 2, "local form finds the +966 card too")
        XCTAssertTrue(find("لا أحد هنا").isEmpty)
    }

    func testSaudiNumbers() {
        XCTAssertEqual(Normalize.saudiMobile("055 000 0001"), "+966550000001")
        XCTAssertEqual(Normalize.saudiMobile("00966550000001"), "+966550000001")
        XCTAssertNil(Normalize.saudiMobile("+966550000001"))
        XCTAssertNil(Normalize.saudiMobile("0110000002"))
        XCTAssertNil(Normalize.saudiMobile("+1 202 555 0107"))
    }

    func testFilters() {
        XCTAssertEqual(book.data.people(in: .company(Normalize.text("شركة النخيل"))).count, 2)
        XCTAssertEqual(book.data.people(in: .noPhone).map(\.card.givenName), ["سلمان", "فهد"])
        XCTAssertEqual(book.data.people(in: .all, conditions: [.noPhone, .email]).count, 1)
        XCTAssertEqual(book.data.people(in: .account("google")).count, 2)
    }

    func testCreateEditDelete() async throws {
        var draft = Draft(accountID: "icloud", groups: ["g1"])
        draft.given = " تجربة "; draft.phones[0].value = "0550000099"
        let saved = await book.save(draft, editing: nil)
        let id = try XCTUnwrap(saved)
        var p = try XCTUnwrap(book.data.people.first { $0.id == id })
        XCTAssertEqual(p.card.givenName, "تجربة")
        XCTAssertEqual(p.groupIDs, ["g1"])

        let phoneID = p.card.phoneNumbers[0].identifier
        var edit = Draft(card: p.card, person: p)
        edit.organization = "جهة جديدة"; edit.phones[0].value = "0550000098"; edit.groups = ["g2"]
        _ = await book.save(edit, editing: p)
        p = try XCTUnwrap(book.data.people.first { $0.id == id })
        XCTAssertEqual(p.organization, "جهة جديدة")
        XCTAssertEqual(p.card.phoneNumbers[0].value.stringValue, "0550000098")
        XCTAssertEqual(p.card.phoneNumbers[0].identifier, phoneID)
        XCTAssertEqual(p.groupIDs, ["g2"])

        await book.delete([p])
        XCTAssertFalse(book.data.people.contains { $0.id == id })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2, "a backup before the edit and one before the deletion")
    }

    func testUntouchedDraftChangesNothing() throws {
        let c = CNMutableContact()
        c.givenName = "س"; c.birthday = DateComponents(month: 2, day: 29)
        c.phoneNumbers = [CNLabeledValue(label: "مخصص", value: CNPhoneNumber(stringValue: "123"))]
        let before = c.copy() as! CNContact
        Draft(card: c, person: Person(card: before, accountID: "", groupIDs: [])).apply(to: c)
        XCTAssertEqual(c.birthday, before.birthday)
        XCTAssertEqual(c.phoneNumbers, before.phoneNumbers)
    }

    func testGroups() async throws {
        await book.createGroup("جديدة", in: "icloud", with: find("خالد"))
        let g = try XCTUnwrap(book.data.accounts[0].groups.first { $0.name == "جديدة" })
        XCTAssertEqual(book.data.people(in: .group(g.id)).count, 1)
        await book.renameGroup(g, to: "معدلة")
        XCTAssertEqual(book.data.group(g.id)?.name, "معدلة")
        await book.remove(find("خالد"), from: g)
        XCTAssertTrue(book.data.people(in: .group(g.id)).isEmpty)
        await book.deleteGroup(g)
        XCTAssertNil(book.data.group(g.id))
    }

    func testGroupRejectsOtherAccounts() async {
        let people = find("عبدالله") + find("خالد")
        await book.add(people, to: work)
        XCTAssertEqual(book.data.people(in: .group("g2"), query: "عبدالله").count, 0)
        XCTAssertEqual(book.data.people(in: .group("g2"), query: "خالد").count, 1)
        XCTAssertNotNil(book.message)
    }

    func testMergeKeepsEverything() async throws {
        let set = try XCTUnwrap(book.data.duplicates.first { $0.people[0].card.givenName == "أحمد" })
        let total = book.data.people.count
        for (p, n) in zip(set.people, ["ملاحظة أولى", "ملاحظة ثانية"]) { try book.backend.setNote(n, p.id) }
        let ok = await book.merge(set.people, into: set.people[0], name: PersonName(given: "أبو سالم"))
        XCTAssertTrue(ok, book.message ?? "")
        XCTAssertEqual(book.data.people.count, total - 1)
        let merged = try XCTUnwrap(find("ابو سالم").first)
        XCTAssertEqual(merged.name, "أبو سالم")
        XCTAssertEqual(merged.card.phoneNumbers.count, 1, "same phone in two forms is one phone")
        XCTAssertEqual(merged.card.emailAddresses.count, 2)
        XCTAssertEqual(merged.card.contactRelations.map(\.value.name), ["أحمد السالم"], "old name kept")
        XCTAssertEqual(find("احمد السالم").count, 1, "and still found by search")
        XCTAssertEqual(try book.backend.note(merged.id), "ملاحظة أولى\n\nملاحظة ثانية")
        XCTAssertFalse(book.data.duplicates.contains { $0.people[0].id == merged.id })
    }

    func testMergeKeepsConflictingValues() {
        func card(_ org: String, _ day: Int, _ phone: String) -> CNMutableContact {
            let c = CNMutableContact(); c.givenName = "س"; c.organizationName = org; c.birthday = DateComponents(year: 1990, month: 5, day: day)
            c.phoneNumbers = [CNLabeledValue(label: nil, value: CNPhoneNumber(stringValue: phone))]
            return c
        }
        let a = card("جهة أ", 1, "0500000001"), b = card("جهة ب", 2, "0500000002")
        XCTAssertFalse(Merger.holdsEverything(a, from: [b]))
        Merger.merge([b], into: a)
        XCTAssertTrue(Merger.holdsEverything(a, from: [b]))
        XCTAssertEqual(a.organizationName, "جهة أ")
        XCTAssertEqual(a.contactRelations.map(\.value.name), ["جهة ب"])
        XCTAssertEqual(a.dates.first?.value.day, 2)
        XCTAssertEqual(a.phoneNumbers.count, 2)
    }

    func testEditKeepsNote() async throws {
        let p = try XCTUnwrap(find("خالد").first)
        try book.backend.setNote("مهم", p.id)
        await book.setCompany("عيادة", for: [p])
        XCTAssertNil(book.message)
        XCTAssertEqual(find("خالد").first?.organization, "عيادة")
        XCTAssertEqual(try book.backend.note(p.id), "مهم")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertFalse(files.contains { $0.hasSuffix(".json") }, "nothing waiting to be put back")
        XCTAssertTrue(files.contains { $0.hasSuffix(".vcf") }, "changing a company keeps a copy first")
    }

    func testCompanies() async throws {
        let c = try XCTUnwrap(book.companies.first { $0.name == "Northwind" })
        await book.renameCompany(c, to: "Northwind")
        XCTAssertNil(book.message, "an unchanged name is not an error")
        await book.renameCompany(c, to: "Northwind Co")
        XCTAssertEqual(book.companies.first { $0.name == "Northwind Co" }?.count, 2)
        await book.setCompany("", for: find("Lina"))
        XCTAssertEqual(book.companies.first { $0.name == "Northwind Co" }?.count, 1)
    }

    func testRemoveCompanyKeepsCards() async throws {
        let total = book.data.people.count
        let shared = try XCTUnwrap(book.companies.first { $0.name == "Northwind" })
        await book.removeCompany(shared)
        XCTAssertFalse(book.companies.contains { $0.id == shared.id })
        XCTAssertEqual(find("Lina").first?.organization, "")

        // This card has no name except its company.
        let only = try XCTUnwrap(book.companies.first { $0.name == "صيانة المكيفات" })
        await book.removeCompany(only)
        XCTAssertEqual(find("صيانة المكيفات").first?.card.givenName, "صيانة المكيفات")
        XCTAssertEqual(book.data.people.count, total)
        XCTAssertNil(book.message)
    }

    func issues(_ kind: IssueKind) -> [Issue] { book.issues.filter { $0.kind == kind } }

    func testPhoneAndEmailRules() {
        XCTAssertEqual(Doctor.repairedPhone("966550000001"), "+966550000001")
        XCTAssertEqual(Doctor.repairedPhone("+9660550000001"), "+966550000001")
        XCTAssertEqual(Doctor.repairedPhone("٥٥٠٠٠٠٠٠١"), "+966550000001")
        for fine in ["0550000001", "+966550000001", "00966550000001", "0110000002", "911", "920000000", "+1 202 555 0107", "*100#", "0110000002,101", "8001234567"] {
            XCTAssertNil(Doctor.repairedPhone(fine), fine)
            XCTAssertNil(Doctor.phoneProblem(fine), fine)
        }
        for wrong in ["055000001", "+96655000001", "12", "05500000011", "رقم"] { XCTAssertNotNil(Doctor.phoneProblem(wrong), wrong) }
        for fine in ["a@example.com", "a.b+c@mail.example.sa"] { XCTAssertFalse(Doctor.emailProblem(fine), fine) }
        XCTAssertEqual(Doctor.repairedEmail("a@gmial.com"), "a@gmail.com")
        XCTAssertEqual(Doctor.repairedEmail(" a@example.com."), "a@example.com")
        XCTAssertTrue(Doctor.emailProblem("a@example"))
        XCTAssertNil(Doctor.repairedEmail("a@example"))
    }

    func testIssuesAreFound() {
        XCTAssertEqual(issues(.samePhone).count, 2)
        XCTAssertEqual(issues(.repeated).map(\.people[0].card.givenName), ["منى"])
        XCTAssertEqual(issues(.phoneFormat).map(\.people[0].card.givenName), ["تركي"])
        XCTAssertEqual(issues(.badPhone).map(\.value), ["055000011"])
        XCTAssertEqual(issues(.badEmail).map(\.value), ["mona@gmial.com"])
        XCTAssertEqual(issues(.nameInCompany).map(\.people[0].name), ["صيانة المكيفات"])
        XCTAssertEqual(issues(.noName).count, 1)
        XCTAssertEqual(issues(.spaces).count, 1)
        XCTAssertEqual(issues(.unreachable).map(\.people[0].card.givenName), ["سلمان"])
    }

    func testRepairs() async throws {
        for kind in [IssueKind.repeated, .phoneFormat, .badEmail, .spaces] {
            await book.repair(kind, issues(kind).flatMap(\.people))
            XCTAssertTrue(issues(kind).isEmpty, kind.title)
        }
        let mona = try XCTUnwrap(find("منى").first)
        XCTAssertEqual(mona.card.phoneNumbers.map(\.value.stringValue), ["+966550000012"])
        XCTAssertEqual(mona.card.emailAddresses.map { $0.value as String }, ["mona@gmail.com"])
        await book.markAsCompany(issues(.nameInCompany)[0].people[0])
        XCTAssertTrue(issues(.nameInCompany).isEmpty)
        await book.setName("جديد", for: issues(.noName)[0].people[0])
        XCTAssertTrue(issues(.noName).isEmpty)
        XCTAssertNil(book.message)
    }

    func testRemoveOnlyFaultyValue() async throws {
        let total = book.data.people.count
        await book.removeValue(issues(.badPhone)[0])
        XCTAssertEqual(find("بدر").first?.card.phoneNumbers.map(\.value.stringValue), ["0550000011"])
        await book.removeValue(issues(.badEmail)[0])
        XCTAssertEqual(find("منى").first?.card.emailAddresses.count, 0)
        XCTAssertEqual(find("منى").first?.card.phoneNumbers.count, 2)
        XCTAssertTrue(issues(.badPhone).isEmpty && issues(.badEmail).isEmpty)
        XCTAssertEqual(book.data.people.count, total)
        XCTAssertNil(book.message)
    }

    func testDetachAndIgnore() async throws {
        let total = book.data.people.count
        let shared = try XCTUnwrap(issues(.samePhone).first { $0.people.contains { $0.card.givenName == "هند" } })
        let hind = try XCTUnwrap(shared.people.first { $0.card.givenName == "هند" })
        await book.detach(shared, owner: hind)
        XCTAssertEqual(find("هند المطيري").first?.card.phoneNumbers.count, 1)
        XCTAssertEqual(find("ياسر").first?.card.phoneNumbers.count, 0)
        XCTAssertEqual(book.data.people.count, total)
        XCTAssertEqual(issues(.samePhone).count, 1)
        book.ignore(issues(.samePhone)[0])
        XCTAssertTrue(issues(.samePhone).isEmpty)
        book.restoreIgnored()
        XCTAssertEqual(issues(.samePhone).count, 1)
    }

    func testUnifyNumbers() async {
        await book.unifyNumbers(book.data.people)
        XCTAssertTrue(book.numbersToUnify(book.data.people).isEmpty)
        XCTAssertEqual(find("خالد").first?.card.phoneNumbers.first?.value.stringValue, "+966550000003")
    }

    func testExportAndImport() async throws {
        let csv = CSV.make(find("سارة"), book.data)
        XCTAssertTrue(csv.contains("شركة النخيل"))
        XCTAssertEqual(CSV.escape("a,\"b\""), "\"a,\"\"b\"\"\"")
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".vcf")
        defer { try? FileManager.default.removeItem(at: file) }
        try book.vCard(find("Lina")).write(to: file)
        await book.importCards(file, into: "icloud")
        XCTAssertEqual(find("Lina").count, 2)
    }

    func testReturnKeySaves() async throws {
        final class Box { var saved: [String] = [] }
        let box = Box()
        struct Host: View {
            let box: Box
            @State private var shown = true
            var body: some View {
                Color.clear.sheet(isPresented: $shown) {
                    NameSheet(title: "اسم", prompt: "", text: "خدمة") { box.saved.append($0) }
                }
            }
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(box: box))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(1.5))
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertTrue(sheet.firstResponder is NSText, "the cursor is in the name field")
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            sheet.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: sheet.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
                isARepeat: false, keyCode: 36)))
        }
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(box.saved, ["خدمة"], "saved exactly once")
        XCTAssertNil(window.attachedSheet)
    }

    func testInitials() {
        func initials(_ g: String, _ f: String) -> String {
            let c = CNMutableContact(); c.givenName = g; c.familyName = f
            return Person(card: c, accountID: "", groupIDs: []).initials.replacingOccurrences(of: "\u{200C}", with: "")
        }
        XCTAssertEqual(initials("❌❌ ريم", "الشهري"), "رش")
        XCTAssertEqual(initials("علي", ""), "ع")
    }

    func testSelfCheckLeavesNothingBehind() async {
        let count = book.data.people.count
        await SelfCheck.run(book)
        XCTAssertEqual(book.message, "Self check passed.")
        XCTAssertEqual(book.data.people.count, count)
    }

    func testBirthdayCountdown() throws {
        let cal = Calendar(identifier: .gregorian)
        let today = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 15))!
        XCTAssertEqual(Snapshot.daysUntilBirthday(find("خالد")[0], from: today), 8)
        XCTAssertEqual(Snapshot.daysUntilBirthday(find("نورة")[0], from: today), 23)
    }

    // MARK: Tools

    func tool(_ name: String, _ args: [String: Any] = [:]) async throws -> [String: Any] {
        let result = try await Tools(book: book).run(name, Args(args))
        return try XCTUnwrap(result as? [String: Any])
    }
    func refused(_ name: String, _ args: [String: Any], line: UInt = #line) async {
        do { _ = try await tool(name, args); XCTFail("should be refused", line: line) } catch {}
    }

    func testInternationalNumberFindsLocalOne() {
        for q in ["+966 55 000 0002", "+966550000002", "00966550000002", "966550000002", "٠٠٩٦٦٥٥٠٠٠٠٠٠٢", "+966 (0)55 000 0002", "0550000002"] {
            XCTAssertEqual(find(q).map(\.name), ["سارة العمري"], q)
        }
        XCTAssertEqual(find("+966 55 000 0001").count, 2, "the local and the international card")
        XCTAssertEqual(find("+20 55 000 0099").count, 0)
        XCTAssertEqual(Normalize.withoutCode("0550000002"), [])
        XCTAssertEqual(Normalize.withoutCode("2025550102"), [], "ten digits may be a local number")
        XCTAssertEqual(Normalize.withoutCode("+1 202 555 0102"), ["2025550102"])
    }

    func testWaitingUpdateIsForgottenOnceInstalled() {
        XCTAssertEqual(Updates.waiting("1.0.3", current: "1.0.2"), "1.0.3")
        XCTAssertEqual(Updates.waiting("1.0.10", current: "1.0.9"), "1.0.10")
        XCTAssertNil(Updates.waiting("1.0.2", current: "1.0.2"))
        XCTAssertNil(Updates.waiting("1.0.1", current: "1.0.2"))
        XCTAssertNil(Updates.waiting("junk", current: "1.0.2"))
        XCTAssertNil(Updates.waiting(nil, current: "1.0.2"))
    }

    func testToolUpdateIsAllOrNothing() async throws {
        let a = try XCTUnwrap(find("خالد").first), b = try XCTUnwrap(find("فهد").first)
        await refused("update_contacts", ["updates": [["ids": [a.id], "job_title": "جديد"], ["ids": [b.id], "remove_phones": ["0559999999"]]]])
        XCTAssertNotEqual(find("خالد").first?.card.jobTitle, "جديد")
        await refused("update_contacts", ["updates": [["ids": [a.id], "jobtitle": "جديد"]]])
        await refused("update_contacts", ["updates": [["ids": [a.id], "birthday": "2020-02-30"]]])
        let r = try await tool("update_contacts", ["updates": [["ids": [a.id, b.id], "company": "جهة", "append_note": "سطر"],
                                                               ]])
        XCTAssertEqual(r["updated"] as? Int, 2)
        XCTAssertEqual(find("خالد").first?.organization, "جهة")
        XCTAssertTrue(try book.backend.note(a.id).hasSuffix("سطر"))
        XCTAssertNil(book.message)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty, "backed up first")
    }

    func testToolCreateReplaceAndGroups() async throws {
        let r = try await tool("create_contacts", ["contacts": [["given": "أداة", "add_phones": ["0550000077", ["value": "0110000077", "label": "work"]], "birthday": "05-09", "add_groups": ["العمل"], "note": "ملاحظة"]]])
        XCTAssertEqual(r["created"] as? Int, 1)
        let p = try XCTUnwrap(find("أداة").first)
        XCTAssertTrue(p.groupIDs.contains("g2"))
        XCTAssertEqual(p.card.birthday?.month, 5)
        XCTAssertEqual(try book.backend.note(p.id), "ملاحظة")
        _ = try await tool("update_contacts", ["updates": [["ids": [String(p.id.prefix(12))], "replace_phones": [["from": "+966550000077", "to": "0550000078"]], "remove_groups": ["العمل"]]]])
        let now = try XCTUnwrap(find("أداة").first)
        XCTAssertEqual(now.card.phoneNumbers.map(\.value.stringValue), ["0550000078", "0110000077"])
        XCTAssertTrue(now.groupIDs.isEmpty)
        XCTAssertEqual(try book.backend.note(p.id), "ملاحظة")
    }

    func testToolsAskBeforeDeleting() async throws {
        let total = book.data.people.count, p = try XCTUnwrap(find("خالد").first)
        let preview = try await tool("delete_contacts", ["ids": [p.id]])
        XCTAssertEqual(preview["needs_confirmation"] as? Bool, true)
        _ = try await tool("delete_group", ["group": "العمل"])
        let pair = find("احمد").map(\.id)
        _ = try await tool("merge_contacts", ["ids": pair])
        XCTAssertEqual(book.data.people.count, total)
        XCTAssertNotNil(book.data.group("g2"))
        _ = try await tool("delete_contacts", ["ids": [p.id], "confirm": true])
        _ = try await tool("merge_contacts", ["ids": pair, "confirm": true])
        XCTAssertEqual(book.data.people.count, total - 2)
        await refused("delete_contacts", ["ids": [p.id], "confirm": true])
        await refused("delete_contacts", ["ids": [], "confirm": true])
    }

    func testPrefixes() async throws {
        XCTAssertEqual(book.prefixes.map(\.count), [2, 1], "د. and د are one prefix")
        XCTAssertEqual(book.data.people(in: .all, prefix: "د").count, 2)
        XCTAssertEqual(book.data.people(in: .all, prefix: "").count, book.data.people.count - 3)
        let p = try XCTUnwrap(find("سارة").first)
        await book.setPrefix(" م. ", for: [p])
        XCTAssertEqual(find("سارة").first?.card.namePrefix, "م.")
        let r = try await tool("search_contacts", ["prefix": "د."])
        XCTAssertEqual(r["total"] as? Int, 2)
    }

    func testEditModeSavesWhenLeaving() async throws {
        let screen = Screen()
        let p = try XCTUnwrap(find("ريم").first)
        var d = Draft(card: try book.backend.fullCard(p.id), person: p)
        XCTAssertTrue(d.same(as: Draft(card: try book.backend.fullCard(p.id), person: p)) == false, "fresh fields have new ids")
        let base = d
        XCTAssertTrue(d.same(as: base))
        d.prefix = "د."
        XCTAssertFalse(d.same(as: base))
        screen.unsaved = (d, p.id)
        await screen.finishSaving(book)
        XCTAssertEqual(find("ريم").first?.card.namePrefix, "د.")
        XCTAssertNil(screen.unsaved)
    }

    func testChangeValueEverywhere() async throws {
        // «د.» and «د» are one value: both cards change.
        let changed = await book.replace(.prefix, "د", with: "دكتور")
        XCTAssertEqual(changed, 2)
        XCTAssertEqual(book.data.people(in: .all, prefix: "دكتور").map(\.card.namePrefix), ["دكتور", "دكتور"])
        XCTAssertEqual(book.prefixes.map(\.name).sorted(), ["أ.", "دكتور"])
        // Joining with an existing value.
        await book.replace(.prefix, "دكتور", with: "أ.")
        XCTAssertEqual(book.prefixes.map(\.count), [3])
        await book.replace(.job, Normalize.text("معلمة"), with: "مدرّسة")
        XCTAssertEqual(find("ريم").first?.card.jobTitle, "مدرّسة")
        await book.replace(.prefix, "ا", with: "")
        XCTAssertTrue(book.prefixes.isEmpty)
        let r = try await tool("rename_value", ["field": "company", "from": "شركة النخيل", "to": "النخيل"])
        XCTAssertEqual(r["contacts"] as? Int, 2)
        XCTAssertEqual(book.data.people(in: .company("النخيل")).count, 2)
        await refused("rename_value", ["field": "colour", "from": "a", "to": "b"])
        XCTAssertNil(book.message)
    }

    func testFacetFilters() async throws {
        XCTAssertEqual(PhoneCode.of("0550000001"), "+966")
        XCTAssertEqual(PhoneCode.of("+966 55 000 0001"), "+966")
        XCTAssertEqual(PhoneCode.of("00971500000000"), "+971")
        XCTAssertEqual(PhoneCode.of("+1 202 555 0107"), "+1")
        XCTAssertEqual(PhoneCode.of("+44 20 7946 0000"), "+44")
        XCTAssertEqual(PhoneCode.of("920000000"), PhoneCode.local)
        XCTAssertEqual(PhoneCode.of("911"), PhoneCode.local)
        XCTAssertEqual(book.data.people(in: .all, facets: [.code: "+971"]).map(\.card.givenName), ["ماجد"])
        XCTAssertEqual(book.data.people(in: .all, facets: [.field(.city): "الرياض"]).count, 1)
        XCTAssertEqual(book.data.people(in: .all, facets: [.field(.country): "السعوديه"]).count, 2, "letter forms fold")
        XCTAssertEqual(book.data.people(in: .all, facets: [.field(.city): "جدة", .code: "+966"]).map(\.card.givenName), ["سارة"])
        XCTAssertEqual(book.data.people(in: .all, facets: [.field(.city): ""]).count, book.data.people.count - 4)
        XCTAssertEqual(book.data.people(in: .all, conditions: [.manyPhones]).count, 4)
        XCTAssertTrue(book.facetValues[.code]?.contains { $0.id == "+971" } == true)
        await book.replace(.city, "riyadh", with: "الرياض")
        XCTAssertEqual(book.data.people(in: .all, facets: [.field(.city): "الرياض"]).count, 2)
        let r = try await tool("search_contacts", ["phone_code": "971"])
        XCTAssertEqual(r["total"] as? Int, 1)
    }

    func testCompanyTree() async throws {
        XCTAssertEqual(Kinds.key("الجمعية التعاونية"), Kinds.key("جمعية البر"))
        let tree = book.companyTree
        let charities = try XCTUnwrap(tree.first { $0.id == Kinds.key("جمعية") })
        XCTAssertEqual(Set(charities.companies.map(\.company.name)), ["الجمعية التعاونية", "جمعية البر"])
        let companies = try XCTUnwrap(tree.first { $0.id == Kinds.key("شركة") })
        XCTAssertEqual(companies.companies.count, 2)
        XCTAssertEqual(tree.last?.id, CompanyKind.others, "one-of-a-kind names go last")
        XCTAssertTrue(tree.last?.companies.contains { $0.company.name == "Northwind" } == true)
        XCTAssertEqual(book.data.people(in: .kind(Kinds.key("جمعية"))).count, 2)

        let palm = try XCTUnwrap(companies.companies.first { $0.company.name == "شركة النخيل" })
        XCTAssertEqual(palm.departments.map(\.department.name).sorted(), ["المالية", "المشاريع"])
        XCTAssertEqual(palm.departments.first { $0.department.name == "المالية" }?.jobs.map(\.name), ["محاسبة"])
        let finance = Scope.place(company: palm.id, department: ValueField.department.key("المالية"), job: nil)
        XCTAssertEqual(book.data.people(in: finance).map(\.card.givenName), ["سارة"])
        XCTAssertEqual(book.placeTitle(palm.id, ValueField.department.key("المالية"), ValueField.job.key("محاسبة")), "شركة النخيل › المالية › محاسبة")

        // Dropping a person on a job title gives them the company, the department and the title; the rest stays.
        let fahad = try XCTUnwrap(find("فهد").first)
        let total = book.data.people.count
        await book.place([fahad], company: "شركة النخيل", department: "المالية", job: "محاسبة")
        let moved = try XCTUnwrap(find("فهد").first)
        XCTAssertEqual([moved.card.organizationName, moved.card.departmentName, moved.card.jobTitle], ["شركة النخيل", "المالية", "محاسبة"])
        XCTAssertEqual(moved.card.emailAddresses.count, 1)
        XCTAssertEqual(book.data.people.count, total)
        XCTAssertEqual(book.data.people(in: finance).count, 2)

        // Renaming the first word moves the company to the other kind.
        let farm = try XCTUnwrap(book.companies.first { $0.name == "جمعية البر" })
        await book.renameCompany(farm, to: "شركة البر")
        XCTAssertEqual(book.companyTree.first { $0.id == Kinds.key("شركة") }?.companies.count, 3)
        XCTAssertNil(book.companyTree.first { $0.id == Kinds.key("جمعية") }, "a kind with one company left joins the others")
    }

    func testBulkEdit() async throws {
        let picked = [try XCTUnwrap(find("ريم").first), try XCTUnwrap(find("فهد").first), try XCTUnwrap(find("هند المطيري").first)]
        let total = book.data.people.count
        await book.bulkEdit(picked, [.company: "جمعية البر", .department: "التطوع", .job: "منسقة", .city: "الطائف", .region: "مكة المكرمة", .country: "السعودية", .prefix: "أ."])
        for name in ["ريم", "فهد", "هند المطيري"] {
            let c = try XCTUnwrap(find(name).first).card
            XCTAssertEqual([c.organizationName, c.departmentName, c.jobTitle, c.namePrefix], ["جمعية البر", "التطوع", "منسقة", "أ."], name)
            XCTAssertEqual(c.postalAddresses.count, 1)
            XCTAssertEqual([c.postalAddresses[0].value.city, c.postalAddresses[0].value.state, c.postalAddresses[0].value.country], ["الطائف", "مكة المكرمة", "السعودية"])
            XCTAssertEqual(c.phoneNumbers.count, name == "فهد" ? 0 : 1, "numbers stay")
        }
        // A card with an address keeps its street; only the city changes. A cleared job is cleared, the rest stays.
        let ahmad = try XCTUnwrap(find("أحمد السالم").first { $0.accountID == "icloud" })
        await book.bulkEdit([ahmad], [.city: "الخبر", .job: ""])
        let a = try XCTUnwrap(find("أحمد السالم").first { $0.accountID == "icloud" }).card
        XCTAssertEqual(a.postalAddresses.first?.value.city, "الخبر")
        XCTAssertEqual(a.postalAddresses.first?.value.country, "السعودية")
        XCTAssertEqual(a.jobTitle, "")
        XCTAssertEqual(a.organizationName, "شركة النخيل")
        XCTAssertEqual(book.data.people.count, total)
        XCTAssertTrue(book.facetValues[.field(.region)]?.contains { $0.name == "مكة المكرمة" } == true)
    }

    func testEveryFieldIsEditable() async throws {
        let salman = try XCTUnwrap(find("سعود المالكي").first)
        let card = try book.backend.fullCard(salman.id)
        var draft = Draft(card: card, person: salman)
        draft.readNote(salman.id, book.backend)
                XCTAssertEqual([draft.previousFamily, draft.phoneticGiven, draft.phoneticFamily], ["الشمري", "Saud", "Al-Maliki"])
        XCTAssertEqual(draft.relations.map(\.value), ["فيصل"])
        XCTAssertEqual(draft.dates.count, 1)
        XCTAssertEqual(draft.social.map(\.user), ["salman"])
        XCTAssertEqual(draft.messaging.map(\.service), ["Telegram"])
        XCTAssertTrue(draft.hasHijri)
        XCTAssertEqual(draft.note, "يحب القهوة")

        // Saving without changes leaves every field as it was.
        let same = card.mutableCopy() as! CNMutableContact
        draft.apply(to: same)
        XCTAssertEqual(same.contactRelations.map(\.value.name), ["فيصل"])
        XCTAssertEqual(same.dates.first?.value.year, 2015)
        XCTAssertEqual(same.socialProfiles.first?.value.username, "salman")
        XCTAssertEqual(same.nonGregorianBirthday?.year, 1410)
        XCTAssertFalse(draft.noteChanged)

        draft.suffix = "الابن"; draft.job = "الرئيس التنفيذي"
        draft.relations.append(Field(label: CNLabelContactRelationFather, value: "محمد"))
        draft.social.append(AccountField(service: "Instagram", user: "salman.a"))
        draft.messaging[0].user = "salman2"
        draft.dates.removeAll()
        draft.hasHijri = false
        draft.note = "يحب القهوة والشاي"
        _ = await book.save(draft, editing: salman)
        let saved = try book.backend.fullCard(salman.id)
        XCTAssertEqual(saved.nameSuffix, "الابن")
        XCTAssertEqual(saved.jobTitle, "الرئيس التنفيذي")
        XCTAssertEqual(saved.contactRelations.map(\.value.name), ["فيصل", "محمد"])
        XCTAssertEqual(saved.socialProfiles.map(\.value.username), ["salman", "salman.a"])
        XCTAssertEqual(saved.instantMessageAddresses.map(\.value.username), ["salman2"])
        XCTAssertTrue(saved.dates.isEmpty)
        XCTAssertNil(saved.nonGregorianBirthday)
        XCTAssertEqual(saved.previousFamilyName, "الشمري")
        XCTAssertEqual(try book.backend.note(salman.id), "يحب القهوة والشاي")
    }

    func testToolEditsEveryList() async throws {
        let p = try XCTUnwrap(find("سعود المالكي").first), id = String(p.id.prefix(12))
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        _ = try await tool("update_contacts", ["updates": [[
            "ids": [id], "previous_family": "العنزي", "phonetic_given": "Saud", "phonetic_company": "Al Birr", "hijri_birthday": "1411-09-01",
            "photo": png.base64EncodedString(),
            "add_related": [["value": "د. ليلى", "label": "المشرف"]], "replace_related": [["from": "فيصل", "to": "فيصل المالكي"]],
            "relabel_phones": [["value": "+966550000017", "label": "work"]],
            "add_urls": ["https://example.com/saud"], "add_dates": [["value": "2020-03-01", "label": "anniversary"]],
            "set_messaging": [["service": "WhatsApp", "username": "+966550000017"]],
            "add_social": ["https://linkedin.com/in/saud"], "add_addresses": [["street": "شارع النخيل", "city": "مكة", "label": "work"]],
        ]]])
        var c = try book.backend.fullCard(p.id)
        XCTAssertEqual(c.previousFamilyName, "العنزي")
        XCTAssertEqual(c.phoneticOrganizationName, "Al Birr")
        XCTAssertEqual(c.nonGregorianBirthday?.month, 9)
        XCTAssertNotNil(c.imageData)
        XCTAssertEqual(c.contactRelations.map(\.value.name), ["فيصل المالكي", "د. ليلى"])
        XCTAssertEqual(c.contactRelations.last?.label, "المشرف")
        XCTAssertEqual(c.phoneNumbers.first?.label, CNLabelWork)
        XCTAssertEqual(c.dates.last?.label, CNLabelDateAnniversary)
        XCTAssertEqual(c.instantMessageAddresses.map(\.value.service), ["WhatsApp"])
        XCTAssertTrue(c.socialProfiles.contains { $0.value.urlString == "https://linkedin.com/in/saud" })

        // Everything written can be read back, and removed again by the value get_contacts shows.
        let got = try await tool("get_contacts", ["ids": [id]])
        let shown = try XCTUnwrap((got["contacts"] as? [[String: Any]])?.first)
        XCTAssertEqual(shown["previous_family"] as? String, "العنزي")
        XCTAssertEqual(shown["hijri_birthday"] as? String, "1411-09-01")
        XCTAssertEqual((shown["related"] as? [[String: String]])?.last, ["value": "د. ليلى", "label": "المشرف"])
        let address = try XCTUnwrap((shown["addresses"] as? [[String: String]])?.last?["value"])
        _ = try await tool("update_contacts", ["updates": [["ids": [id], "remove_urls": ["example.com/saud/"], "remove_addresses": [address],
                                                            "remove_related": ["د. ليلى"], "set_dates": [], "photo": "", "hijri_birthday": ""]]])
        c = try book.backend.fullCard(p.id)
        XCTAssertFalse(c.urlAddresses.contains { ($0.value as String).contains("example.com") })
        XCTAssertFalse(c.postalAddresses.contains { $0.value.street == "شارع النخيل" })
        XCTAssertEqual(c.contactRelations.map(\.value.name), ["فيصل المالكي"])
        XCTAssertTrue(c.dates.isEmpty)
        XCTAssertNil(c.imageData)
        XCTAssertNil(c.nonGregorianBirthday)

        // A value that is not on the card refuses the whole save.
        await refused("update_contacts", ["updates": [["ids": [id], "job_title": "لا", "remove_urls": ["nothing.example"]]]])
        await refused("update_contacts", ["updates": [["ids": [id], "add_dates": ["2020-02-30"]]]])
        await refused("update_contacts", ["updates": [["ids": [id], "photo": "not a picture"]]])
        XCTAssertNotEqual(try book.backend.fullCard(p.id).jobTitle, "لا")
    }

    /// A picture of one colour above another, tall or wide.
    private func sample(_ w: Int, _ h: Int, _ top: NSColor, _ bottom: NSColor) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(bottom.cgColor); c.fill(CGRect(x: 0, y: 0, width: w, height: h / 2))
        c.setFillColor(top.cgColor); c.fill(CGRect(x: 0, y: h / 2, width: w, height: h - h / 2))
        return c.makeImage()!
    }
    private func color(_ i: CGImage, _ x: Double, _ y: Double) -> NSColor {
        NSBitmapImageRep(cgImage: i).colorAt(x: Int(Double(i.width) * x), y: Int(Double(i.height) * y))!.usingColorSpace(.sRGB)!
    }

    func testPosterFile() throws {
        XCTAssertTrue(PosterStore.available, "the private classes are still in macOS")
        let poster = try PosterImage.make(sample(1000, 1000, .red, .blue), for: "x"), shown = try XCTUnwrap(PosterImage.image(poster))
        XCTAssertEqual([shown.width, shown.height], [1284, 2778])
        XCTAssertGreaterThan(color(shown, 0.5, 0.2).redComponent, 0.8, "the top stays at the top")
        XCTAssertGreaterThan(color(shown, 0.5, 0.8).blueComponent, 0.8)
        let files = try Zip.unpack(poster.data)
        XCTAssertFalse(files.values.contains { $0.range(of: Data("00000000-0000-4000".utf8)) != nil }, "identifiers are new")
        let manifest = try XCTUnwrap(PropertyListSerialization.propertyList(from: XCTUnwrap(files["manifest.plist"]), format: nil) as? [String: Any])
        XCTAssertNotNil(poster.metadata?.range(of: Data((manifest["configurationUUID"] as! String).utf8)))
        XCTAssertThrowsError(try Zip.unpack(poster.data.prefix(500)))
        // The picture follows the pointer: dragged down, its upper part shows.
        let tall = CGSize(width: 300, height: 2000), moved = PosterCrop().dragged(CGSize(width: 0, height: 100), in: tall, shown: 208)
        XCTAssertEqual(PosterCrop().frame(in: tall).minY - moved.frame(in: tall).minY, 100 * 300 / 208, accuracy: 0.01)
        XCTAssertEqual(PosterCrop().dragged(CGSize(width: 0, height: 9999), in: tall, shown: 208).frame(in: tall).minY, 0, accuracy: 0.01)
        // The corner crop stays inside the picture.
        XCTAssertEqual(PosterCrop(zoom: 2, x: 0, y: 1).frame(in: CGSize(width: 4000, height: 2000)).minX, 0)
        XCTAssertEqual(PosterCrop(zoom: 2, x: 0, y: 1).frame(in: CGSize(width: 4000, height: 2000)).maxY, 2000, accuracy: 0.01)
    }

    func testPosterEdits() async throws {
        let p = try XCTUnwrap(find("سارة").first), id = String(p.id.prefix(12))
        let red = try PosterImage.encode(sample(300, 600, .red, .red), .png, 1).base64EncodedString(), blue = try PosterImage.encode(sample(300, 600, .blue, .blue), .png, 1).base64EncodedString()
        await refused("get_picture", ["id": id])
        await refused("set_poster", ["ids": [id], "action": "restore"])
        await refused("set_poster", ["ids": [id], "image": "nothing"])
        await refused("set_poster", ["ids": [id], "use_photo": true])
        _ = try await tool("set_poster", ["ids": [id], "image": red])
        _ = try await tool("set_poster", ["ids": [id], "image": blue, "zoom": 2, "x": 0.3])
        var all = try book.backend.posters([p.id])
        XCTAssertEqual(all.count, 1, "the old one is replaced, not piled up")
        func isBlue() async -> Bool { await book.posterPicture(p.id).map { color($0, 0.5, 0.5).blueComponent > 0.8 } ?? false }
        var now = await isBlue(); XCTAssertTrue(now)
        _ = try await tool("set_poster", ["ids": [id], "action": "restore"])
        now = await isBlue(); XCTAssertFalse(now)
        _ = try await tool("set_poster", ["ids": [id], "action": "restore"])
        now = await isBlue(); XCTAssertTrue(now, "restoring twice goes back")

        let got = try await tool("get_picture", ["id": id])
        XCTAssertLessThanOrEqual(got["height"] as? Int ?? 9999, 1000)
        XCTAssertNotNil(PosterImage.picture(try XCTUnwrap(Data(base64Encoded: got["jpeg"] as? String ?? ""))))
        let found = try await tool("search_contacts", ["has_poster": true])
        XCTAssertEqual(found["total"] as? Int, 1)
        let asked = try await tool("set_poster", ["ids": [id], "action": "remove"])
        XCTAssertEqual(asked["needs_confirmation"] as? Bool, true)
        all = try book.backend.posters([p.id]); XCTAssertEqual(all.count, 1)
        _ = try await tool("set_poster", ["ids": [id], "action": "remove", "confirm": true])
        all = try book.backend.posters(nil); XCTAssertTrue(all.isEmpty)
    }

    func testMergeKeepsPoster() async throws {
        let two = find("احمد"), keep = two[0], other = two[1]
        _ = await book.setPoster(sample(300, 600, .red, .red), for: [other])
        _ = await book.merge(two, into: keep, name: PersonName(keep.card))
        XCTAssertFalse(book.data.people.contains { $0.id == other.id })
        XCTAssertEqual(try book.backend.posters(nil).map(\.contactID), [keep.id])
        XCTAssertTrue(book.posters.contains(keep.id))
    }

    /// The arrows move the picture, and Return saves what is seen.
    func testPosterEditorMovesAndSaves() async throws {
        struct Host: View {
            let book: Book, person: Person, picture: CGImage
            @State private var shown = true
            var body: some View { Color.clear.sheet(isPresented: $shown) { PosterEditor(person: person, current: picture).appLanguage() }.environment(book) }
        }
        let p = try XCTUnwrap(find("سارة").first)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(book: book, person: p, picture: sample(300, 2000, .red, .blue)))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .seconds(1.5))
        let sheet = try XCTUnwrap(window.attachedSheet)
        func press(_ text: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                sheet.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: sheet.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
            }
        }
        try press("\r", 36)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNotNil(window.attachedSheet, "an unchanged poster is not saved again")
        for _ in 0..<20 { try press("\u{F701}", 125, [.function, .numericPad]); try await Task.sleep(for: .milliseconds(20)) }
        try press("\r", 36)
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertNil(window.attachedSheet, "the sheet closes after saving")
        let picture = await book.posterPicture(p.id), saved = try XCTUnwrap(picture)
        XCTAssertGreaterThan(color(saved, 0.5, 0.85).redComponent, 0.8, "the upper part fills the poster")
    }

    /// The Mac's default account may hold no cards and not be on the phone.
    func testNewCardsGoWhereTheCardsAre() async throws {
        (book.backend as! DemoBackend).defaultAccountID = "google"
        XCTAssertEqual(book.homeAccountID, "icloud")
        _ = try await tool("create_contacts", ["contacts": [["given": "جديد", "add_phones": ["0550000077"]]]])
        XCTAssertEqual(find("0550000077").first?.accountID, "icloud")
        _ = try await tool("create_contacts", ["account": "Google", "contacts": [["given": "آخر", "add_phones": ["0550000076"]]]])
        XCTAssertEqual(find("0550000076").first?.accountID, "google", "a named account is respected")
    }

    /// A poster travels to the phone only when its card is saved too, and that must leave the card and its note as they were.
    func testPosterSavesCard() async throws {
        let p = try XCTUnwrap(find("سعود المالكي").first), demo = book.backend as! DemoBackend, before = try demo.fullCard(p.id)
        let red = sample(300, 600, .red, .red)
        for step in 1...3 {
            let ok = step == 1 ? await book.setPoster(red, for: [p]) : step == 2 ? await book.removePosters([p]) : await book.restorePoster(p)
            XCTAssertTrue(ok)
            XCTAssertEqual(demo.saves[p.id], step)
        }
        XCTAssertEqual(try demo.fullCard(p.id), before)
        XCTAssertEqual(try demo.note(p.id), "يحب القهوة")
        let shown = await book.posterPicture(p.id)
        XCTAssertNotNil(shown)
    }

    func testPhoneBeginnings() {
        func to(_ n: String, _ from: String..., with new: String = "+966") -> String? {
            if case .to(let s) = PhonePrefix.change(n, from: from, to: new) { s } else { nil }
        }
        XCTAssertEqual(to("055 000 0001", "05"), "+966550000001", "only the zero goes")
        XCTAssertEqual(to("055 000 0001", "05", with: "+9665"), "+966550000001")
        XCTAssertEqual(to("0110000002", "01"), "+966110000002")
        XCTAssertEqual(to("00966550000001", "00966"), "+966550000001")
        XCTAssertEqual(to("966550000001", "966", "05"), "+966550000001")
        XCTAssertEqual(to("9660550000001", "966"), "+966550000001")
        XCTAssertEqual(to("+966 055 000 0001", "+9660"), "+966550000001")
        XCTAssertEqual(to("550000001", "5"), "+966550000001")
        XCTAssertEqual(to("+966550000001", "+9665", with: "05"), "0550000001")
        XCTAssertEqual(to("٠٥٥٠٠٠٠٠٠١", "05"), "+966550000001")
        XCTAssertEqual(to("\u{202A}0550000001\u{202C}", "05"), "+966550000001")
        XCTAssertEqual(PhonePrefix.change("055000011", from: ["05"], to: "+966"), .wrong, "a digit is missing, so it stays")
        XCTAssertEqual(PhonePrefix.change("+966550000001", from: ["+966"], to: "+966"), .none)
        XCTAssertEqual(PhonePrefix.change("911", from: ["9"], to: "+966"), .none, "short numbers are never touched")
        XCTAssertEqual(PhonePrefix.change("0550000001,12", from: ["05"], to: "+966"), .none)
        XCTAssertEqual(["0550000001", "+966550000001", "00966550000001", "966550000001", "550000001", "+9660550000001", "920000001", "911"].map(PhonePrefix.beginning),
                       ["05", "+966", "00966", "966", "5", "+9660", "920", nil])
    }

    func testReplaceBeginnings() async throws {
        let before = book.data.people.map { $0.card.phoneNumbers.count }.reduce(0, +)
        let plan = try await tool("replace_phone_beginning", ["from": ["05", "966"], "to": "+966"])
        XCTAssertEqual(plan["needs_confirmation"] as? Bool, true)
        XCTAssertEqual(plan["left_as_is_wrong_length"] as? [String], ["055000011"])
        XCTAssertEqual(find("نورة").first?.card.phoneNumbers[0].value.stringValue, "0550000004", "a preview changes nothing")
        _ = try await tool("replace_phone_beginning", ["from": ["05", "966"], "to": "+966", "confirm": true])
        XCTAssertEqual(find("نورة").first?.card.phoneNumbers[0].value.stringValue, "+966550000004")
        XCTAssertEqual(find("تركي").first?.card.phoneNumbers[0].value.stringValue, "+966550000013")
        XCTAssertEqual(book.data.people.map { $0.card.phoneNumbers.count }.reduce(0, +), before)
        XCTAssertEqual(book.data.phoneBeginnings.first { $0.id == "05" }?.count, 1)
    }

    func testCompanyByEmail() async throws {
        XCTAssertEqual(Mail.domain(" A@EXAMPLE.edu "), "example.edu")
        XCTAssertNil(Mail.domain("a@b"))
        XCTAssertEqual(book.data.emailDomains.first?.name, "@example.com")
        let people = book.data.people(domains: ["example.com"]), with = people.filter { !$0.organization.isEmpty }
        let plan = try await tool("set_company_by_email", ["domains": ["@example.com"], "company": "جامعة المثال", "keep_existing": true])
        XCTAssertEqual(plan["would_update"] as? Int, people.count - with.count)
        XCTAssertEqual(with.first?.organization, book.data.people.first { $0.id == with[0].id }?.organization)
        _ = try await tool("set_company_by_email", ["domains": ["@example.com"], "company": "جامعة المثال", "keep_existing": true, "confirm": true])
        XCTAssertEqual(book.data.people.first { $0.id == with[0].id }?.organization, with[0].organization)
        _ = try await tool("set_company_by_email", ["domains": ["example.com"], "company": "جامعة المثال", "confirm": true])
        XCTAssertEqual(book.data.people(in: .company(Normalize.text("جامعة المثال"))).count, people.count)
    }

    func testValueToGroupAndBack() async throws {
        let count = book.data.people.count
        _ = try await tool("value_to_group", ["field": "company", "value": "شركة النخيل"])
        let g = try XCTUnwrap(book.data.accounts.flatMap(\.groups).first { $0.name == "شركة النخيل" })
        XCTAssertEqual(book.data.people(in: .group(g.id)).count, 2)
        _ = try await tool("value_to_group", ["field": "company", "value": "شركة النخيل"])
        XCTAssertEqual(book.data.accounts.flatMap(\.groups).filter { $0.name == "شركة النخيل" }.count, 1, "the same group is used again")
        // A company spread over two accounts gets a group in each.
        _ = try await tool("value_to_group", ["field": "company", "value": "مستشفى الواحة"])
        XCTAssertEqual(book.data.accounts.flatMap(\.groups).filter { $0.name == "مستشفى الواحة" }.map(\.accountID).sorted(), ["google", "icloud"])

        _ = try await tool("group_to_value", ["group": "العمل", "field": "suffix", "confirm": true])
        XCTAssertEqual(book.data.people(in: .group("g2")).map(\.card.nameSuffix), ["العمل", "العمل", "العمل"])
        _ = try await tool("group_to_value", ["group": "العمل", "field": "company", "value": "شركة", "keep_existing": true, "delete_group": true])
        XCTAssertNotNil(book.data.group("g2"), "a preview deletes nothing")
        _ = try await tool("group_to_value", ["group": "العائلة", "field": "city", "value": "مكة", "delete_group": true, "confirm": true])
        XCTAssertNil(book.data.group("g1"))
        XCTAssertEqual(book.data.people(.city, "مكه").count, 2)
        XCTAssertEqual(book.data.people.count, count)
    }

    func testCallerPoster() async throws {
        let p = try XCTUnwrap(find("ماجد").first)
        let info = book.callerInfo(p)
        XCTAssertEqual([info.job, info.company], ["مهندس برمجيات", "Northwind"])
        XCTAssertTrue(info.text.contains("العمل") && info.text.contains("دبي"))
        XCTAssertFalse(book.callerInfo(find("سعود").first!).text.contains("القهوة"), "the note is private unless asked for")
        let own = sample(300, 600, .red, .red)
        let saved = await book.setPoster(own, for: [p]); XCTAssertTrue(saved)
        _ = try await tool("set_poster", ["ids": [p.id], "action": "info"])
        let poster = try await book.poster(p.id), first = try XCTUnwrap(poster)
        // Nothing changed: not drawn again. Changed: drawn again, still over the first picture.
        await book.renewCallerPosters()
        let same = try await book.poster(p.id); XCTAssertEqual(same?.data, first.data)
        _ = try await tool("update_contacts", ["updates": [["ids": [p.id], "job_title": "مدير تقني"]]])
        await book.renewCallerPosters()
        let renewed = try await book.poster(p.id); XCTAssertNotEqual(renewed?.data, first.data)
        // The original picture comes back, not an older text.
        let back = await book.restorePoster(p); XCTAssertTrue(back)
        let shown = await book.posterPicture(p.id)
        XCTAssertNotNil(shown)
        // A poster chosen by the user is never drawn over.
        let mine = try await book.poster(p.id)
        _ = try await tool("update_contacts", ["updates": [["ids": [p.id], "job_title": "متقاعد"]]])
        await book.renewCallerPosters()
        let after = try await book.poster(p.id); XCTAssertEqual(after?.data, mine?.data)
        do { _ = try await tool("set_poster", ["ids": [find("0550000014")[0].id], "action": "info"]); XCTFail("nothing to write") } catch {}
        // Written for looking at.
        let dir = FileManager.default.temporaryDirectory.appending(path: "caller", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (n, who, back) in [("plain", "سعود", nil), ("picture", "ماجد", own), ("doctor", "خالد", nil)] as [(String, String, CGImage?)] {
            let q = find(who).first!, note = n == "plain" ? "يريد الاستفسار عن موعد الدورة القادمة وتأكيد التسجيل" : ""
            try PosterImage.encode(CallerPoster.draw(book.callerInfo(q, note: note), background: back, photo: n == "doctor" ? own : nil), .jpeg, 0.9).write(to: dir.appending(path: n + ".jpg"))
        }
        print("CALLER", dir.path)
    }

    func testDeletingTakesPosterAlong() async throws {
        let p = try XCTUnwrap(find("ريم").first)
        let saved = await book.makeCallerPosters([p]); XCTAssertTrue(saved)
        await book.delete([p])
        XCTAssertEqual(try book.backend.posters(nil).count, 0)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasSuffix(".poster") }, "kept in the backup")
    }

    /// The system refuses to delete a group while a card in it has a note.
    func testDeleteGroupWithNotes() async throws {
        let p = try XCTUnwrap(find("سعود المالكي").first)
        await book.add([p], to: work)
        _ = try await tool("group_to_value", ["group": "العمل", "field": "department", "value": "HCI", "delete_group": true, "confirm": true])
        XCTAssertNil(book.data.group("g2"))
        XCTAssertEqual(book.data.people(.department, "hci").count, 4)
        XCTAssertEqual(try book.backend.note(p.id), "يحب القهوة")
    }

    // MARK: Lost numbers and undo

    private var demo: DemoBackend { book.backend as! DemoBackend }
    /// Everything on every card, its groups and its note, whatever its identifier.
    private func picture() throws -> [String] {
        let s = demo.load(), names = Dictionary(uniqueKeysWithValues: s.accounts.flatMap(\.groups).map { ($0.id, $0.name) })
        return try s.people.map { p in
            let c = p.card
            let lists = [c.phoneNumbers.map { ($0.label ?? "") + $0.value.stringValue }, c.emailAddresses.map { $0.value as String }, c.postalAddresses.map(\.value.city),
                         c.contactRelations.map(\.value.name), c.socialProfiles.map(\.value.username), c.instantMessageAddresses.map(\.value.username), c.dates.map { "\($0.value.year)" }]
            return ([c.namePrefix, c.givenName, c.familyName, c.nameSuffix, c.organizationName, c.departmentName, c.jobTitle, c.previousFamilyName, p.accountID,
                     "\(c.birthday?.month ?? 0)", "\(c.nonGregorianBirthday?.month ?? 0)", "\(c.contactType.rawValue)", try book.backend.note(p.id)]
                + lists.map { $0.joined(separator: ",") } + [p.groupIDs.compactMap { names[$0] }.sorted().joined(separator: ",")]).joined(separator: "|")
        }.sorted() + s.accounts.flatMap(\.groups).map(\.name).sorted()
    }
    /// Does something, takes it back, repeats it, takes it back again. The database must match each time.
    private func roundTrip(_ what: String, line: UInt = #line, _ work: () async throws -> Void) async throws {
        let before = try picture(), steps = book.history.undo.count
        try await work()
        let after = try picture()
        XCTAssertNotEqual(before, after, what, line: line)
        XCTAssertEqual(book.history.undo.count, steps + 1, "\(what): one change", line: line)
        for _ in 0..<2 {
            var ok = await book.travel(back: true); XCTAssertTrue(ok, what, line: line)
            XCTAssertEqual(try picture(), before, "\(what): undone", line: line)
            ok = await book.travel(back: false); XCTAssertTrue(ok, what, line: line)
            XCTAssertEqual(try picture(), after, "\(what): repeated", line: line)
        }
        let ok = await book.travel(back: true); XCTAssertTrue(ok, what, line: line)
        XCTAssertEqual(try picture(), before, what, line: line)
        XCTAssertNil(book.message, line: line)
    }

    /// The database once reported success and dropped the numbers of 21 cards.
    func testNumbersLostInASaveComeBack() async throws {
        let people = book.data.people(in: .company(Normalize.text("شركة النخيل"))), numbers = people.map { $0.card.phoneNumbers.map(\.value.stringValue) }
        demo.savesThatLoseNumbers = 1
        await book.setCompany("النخيل", for: people)
        XCTAssertNil(book.message)
        let saved = try book.backend.fullCards(people.map(\.id))
        XCTAssertEqual(saved.map { $0.phoneNumbers.map(\.value.stringValue) }, numbers)
        XCTAssertEqual(Set(saved.map(\.organizationName)), ["النخيل"])
    }
    func testNumbersThatStayLostAreReportedAndUndone() async throws {
        let p = try XCTUnwrap(find("خالد").first), before = try picture()
        demo.savesThatLoseNumbers = 4
        await book.setCompany("عيادة", for: [p])
        XCTAssertTrue(book.message?.contains("خالد") == true, "the person is told whose card it is")
        XCTAssertTrue(try book.backend.fullCard(p.id).phoneNumbers.isEmpty)
        book.message = nil
        let ok = await book.travel(back: true)
        XCTAssertTrue(ok)
        XCTAssertEqual(try picture(), before)
    }

    func testUndoEverything() async throws {
        let a = find("احمد"), saud = try XCTUnwrap(find("سعود المالكي").first), khaled = try XCTUnwrap(find("خالد").first)
        try await roundTrip("company") { await book.renameCompany(book.companies.first { $0.name == "شركة النخيل" }!, to: "جديدة") }
        try await roundTrip("remove company") { await book.removeCompany(book.companies.first { $0.name == "Northwind" }!) }
        try await roundTrip("many fields") { await book.bulkEdit([khaled, saud], [.city: "أبها", .job: "مدير"]) }
        try await roundTrip("numbers") { await book.unifyNumbers(book.data.people) }
        try await roundTrip("repair") { await book.repair(.repeated, issues(.repeated).flatMap(\.people)) }
        try await roundTrip("delete with note") { await book.delete([saud], withNotes: true) }
        let again = try XCTUnwrap(find("سعود المالكي").first)
        try await roundTrip("delete many") { await book.delete([again, find("نورة")[0], find("ماجد")[0]], withNotes: true) }
        for (p, n) in zip(a, ["أولى", "ثانية"]) { try book.backend.setNote(n, p.id) }
        try await roundTrip("merge") {
            _ = try await tool("merge_contacts", ["ids": a.map(\.id), "confirm": true])
        }
    }
    func testUndoGroups() async throws {
        try await roundTrip("new group") { await book.createGroup("سفر", in: "icloud", with: find("خالد") + find("هند")) }
        try await roundTrip("rename group") { await book.renameGroup(work, to: "الشغل") }
        try await roundTrip("delete group") { await book.deleteGroup(work) }
        let now = try XCTUnwrap(book.data.accounts[0].groups.first { $0.name == "العمل" })
        XCTAssertEqual(book.data.people(in: .group(now.id)).count, 3, "its people are back in it")
        try await roundTrip("join") { await book.add(find("خالد"), to: now) }
        try await roundTrip("leave") { await book.remove(find("سارة"), from: now) }
        try await roundTrip("group to value") {
            _ = try await tool("group_to_value", ["group": "العمل", "field": "department", "value": "HCI", "delete_group": true, "confirm": true])
        }
    }
    func testUndoNewAndEditedCard() async throws {
        try await roundTrip("new card") {
            _ = try await tool("create_contacts", ["contacts": [["given": "أداة", "add_phones": ["0550000077"], "add_groups": ["العمل"], "note": "ملاحظة"]]])
        }
        let p = try XCTUnwrap(find("خالد").first)
        try await roundTrip("edit with note") {
            _ = try await tool("update_contacts", ["updates": [["ids": [p.id], "job_title": "مدير", "set_phones": ["0550000090"], "birthday": "", "note": "جديدة", "add_groups": ["العمل"]]]])
        }
    }
    func testUndoPoster() async throws {
        let p = try XCTUnwrap(find("ريم").first)
        await book.setPoster(sample(300, 600, .red, .red), for: [p])
        let red = try XCTUnwrap(demo.posters([p.id]).first?.data)
        await book.setPoster(sample(300, 600, .blue, .blue), for: [p])
        await book.travel(back: true)
        XCTAssertEqual(demo.posters([p.id]).map(\.data), [red])
        await book.delete([p])
        await book.travel(back: true)
        let back = try XCTUnwrap(find("ريم").first)
        XCTAssertNotEqual(back.id, p.id)
        XCTAssertEqual(demo.posters([back.id]).map(\.data), [red], "the poster comes back with the card")
        await book.travel(back: true)
        XCTAssertTrue(demo.posters(nil).isEmpty)
        XCTAssertNil(book.nextUndo)
        XCTAssertNil(book.message)
    }

    func testUndoKeepsNewerValues() async throws {
        let p = try XCTUnwrap(find("خالد").first)
        await book.bulkEdit([p], [.job: "مدير", .department: "الإدارة"])
        // As if edited on the phone.
        let c = CardPart.open(try book.backend.fullCard(p.id)); c.jobTitle = "رئيس"
        try demo.perform([.update(c)])
        await book.travel(back: true)
        let now = try book.backend.fullCard(p.id)
        XCTAssertEqual(now.jobTitle, "رئيس"); XCTAssertEqual(now.departmentName, "الأسنان")
        XCTAssertNotNil(book.message, "the person is told")
    }

    func testHistoryStaysOnDisk() async throws {
        let place = folder.appending(path: "Undo"), backend = DemoBackend()
        func open() async -> Book { let b = Book(backend, backupFolder: folder, historyFolder: place, defaults: UserDefaults(suiteName: "tests-\(ProcessInfo.processInfo.processIdentifier)")!); await b.start(); return b }
        book = await open()
        let before = try picture()
        await book.delete(find("خالد"))
        await book.setCompany("جهة", for: find("سارة"))
        book = await open()
        XCTAssertEqual(book.history.undo.count, 2)
        await book.travel(back: true)
        await book.travel(back: true)
        XCTAssertEqual(try picture(), before)
        book = await open()
        XCTAssertNil(book.nextUndo)
        for i in 0..<(History.limit + 3) { await book.setCompany("جهة \(i)", for: find("سارة")) }
        XCTAssertEqual(book.history.undo.count, History.limit)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.path).count, History.limit + 1, "older ones are removed")
    }

    func testUndoTools() async throws {
        await refused("undo", [:])
        _ = try await tool("rename_company", ["from": "شركة النخيل", "to": "جديدة"])
        let list = try await tool("list_changes")
        XCTAssertEqual((list["can_undo"] as? [Any])?.count, 1)
        let ask = try await tool("undo"), plan = try XCTUnwrap(ask["would_undo"] as? [String: Any])
        XCTAssertEqual(plan["contacts_changed"] as? Int, 2)
        XCTAssertEqual(find("سارة").first?.organization, "جديدة", "asking changes nothing")
        await refused("undo", ["id": "another", "confirm": true])
        _ = try await tool("undo", ["id": plan["id"] as! String, "confirm": true])
        XCTAssertEqual(find("سارة").first?.organization, "شركة النخيل")
        _ = try await tool("redo", ["confirm": true])
        XCTAssertEqual(find("سارة").first?.organization, "جديدة")
        await refused("redo", ["confirm": true])
    }

    func testNumberOutsideThePhoneField() async throws {
        let p = try XCTUnwrap(find("سلمان").first), c = CardPart.open(try book.backend.fullCard(p.id))
        c.socialProfiles = [CNLabeledValue(label: nil, value: CNSocialProfile(urlString: nil, username: "\u{202D}+966 55 000 0021\u{202C}", userIdentifier: nil, service: "WhatsApp")),
                            CNLabeledValue(label: nil, value: CNSocialProfile(urlString: nil, username: "salman2030", userIdentifier: nil, service: "X"))]
        c.instantMessageAddresses = [CNLabeledValue(label: nil, value: CNInstantMessageAddress(username: "0550000021", service: "WhatsApp"))]
        try demo.perform([.update(c)])
        await book.reload()
        XCTAssertEqual(issues(.strayPhone).map(\.people[0].id), [p.id])
        _ = try await tool("fix_issues", ["kind": "strayPhone"])
        let now = try book.backend.fullCard(p.id)
        XCTAssertEqual(now.phoneNumbers.map(\.value.stringValue), ["+966 55 000 0021"])
        XCTAssertEqual(now.socialProfiles.count, 2, "the rest stays")
        XCTAssertTrue(issues(.strayPhone).isEmpty)
    }

    func testVersions() throws {
        func v(_ s: String) throws -> Version { try XCTUnwrap(Version(s)) }
        XCTAssertLessThan(try v("1.9"), try v("1.10.0"))
        XCTAssertEqual(try v("1.0"), try v("1.0.0"))
        for bad in ["", "1.", "1.x", "v1", "-1", "1.2.3.4.5"] { XCTAssertNil(Version(bad), bad) }
    }

    /// Switching the interface language must not redraw and resend every info poster.
    func testPosterMarkIgnoresLanguage() throws {
        let p = try XCTUnwrap(find("سعود المالكي").first), mark = book.callerInfo(p).mark
        XCTAssertTrue(mark.contains("جمعية البر") && mark.contains("فيصل"))
        XCTAssertFalse(mark.contains(CNLabeledValue<NSString>.localizedString(forLabel: CNLabelContactRelationBrother)), "labels are kept in their raw form")
    }

    func testArabicCountsAndCountries() {
        XCTAssertEqual(tr("Delete \(2) contacts?"), "حذف جهتي اتصال؟")
        XCTAssertEqual(tr("Delete \(5) contacts?"), "حذف 5 جهات اتصال؟")
        XCTAssertEqual(tr("Delete \(2790) contacts?"), "حذف 2,790 جهة اتصال؟")
        XCTAssertEqual(PhoneCode.name("966"), "المملكة العربية السعودية")
    }
}
