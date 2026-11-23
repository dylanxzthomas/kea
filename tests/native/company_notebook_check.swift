import Foundation

@main enum CompanyNotebookCheck {
    static var passed = 0
    static func check(_ condition: @autoclosure () -> Bool, _ label: String, line: Int = #line) {
        guard condition() else { fatalError("FAILED (line \(line)): \(label)") }
        passed += 1
    }

    @MainActor static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kea-notebook-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ResearchFileStore(directory: root)
        var now = Date(timeIntervalSince1970: 1_795_000_000)
        let clock = { now }

        // Identity: exact ticker plus canonical ten-digit issuer number.
        let goog = CompanyNoteIdentity(symbol: "GOOG", cik: "0001652044")!
        let googl = CompanyNoteIdentity(ResearchCompany(symbol: "GOOGL", name: "Alphabet", cik: "0001652044"))!
        check(CompanyNoteIdentity(symbol: " goog ", cik: "1652044") == goog, "ticker case/space and unpadded CIK canonicalize")
        check(goog != googl && goog.sameIssuer(as: googl), "share classes stay separate but share the issuer")
        for (symbol, cik) in [("GOOG", ""), ("GOOG", "0000000000"), ("GOOG", "12345678901"), ("GOOG", "16520x4"), ("", "0001652044"), ("1GOOG", "0001652044")] {
            check(CompanyNoteIdentity(symbol: symbol, cik: cik) == nil, "reject identity \(symbol)/\(cik)")
        }
        check(CompanyNoteIdentity(ResearchCompany(symbol: "ZZZ", name: "ZZZ", cik: "")) == nil, "followed ticker without issuer can't take notes")
        let decodedPadded = try? JSONDecoder().decode(CompanyNoteIdentity.self, from: Data(#"{"symbol":"GOOG","cik":"1652044"}"#.utf8))
        check(decodedPadded == nil, "stored identities are never silently re-keyed")

        // Source-link validation keeps original https addresses exactly.
        let good = [
            "https://www.sec.gov/Archives/edgar/data/1652044/000165204425000014/goog-20241231.htm",
            "https://abc.xyz/investor/static/pdf/2025Q3_alphabet_earnings_release.pdf?cache=1#page=2",
            "https://investor.example.co.uk:8443/news/item"
        ]
        for url in good { check(CompanyNote.checkSource(url) == .valid, "accept \(url)") }
        let bad: [(String, CompanyNote.SourceCheck)] = [
            ("", .empty), ("http://www.sec.gov/x", .notHTTPS), ("javascript:alert(1)", .notHTTPS), ("file:///etc/hosts", .notHTTPS),
            ("ftp://example.com/a", .notHTTPS), ("www.sec.gov/x", .notHTTPS),
            ("https://user:pw@example.com/a", .credentials), ("https://token@example.com/a", .credentials),
            ("https://exa mple.com/a", .malformed), ("https://example.com/a b", .malformed), ("https://example.com/\n", .malformed),
            ("https://localhost/a", .malformed), ("https://", .malformed), ("https://.example.com", .malformed),
            ("https://example..com", .malformed), ("https://example.com:0/a", .malformed),
            ("https://example.com/" + String(repeating: "a", count: 2050), .tooLong)
        ]
        for (url, expected) in bad { check(CompanyNote.checkSource(url) == expected, "reject \(url.prefix(40)) as \(expected)") }

        // Drafts: blank rows ignored, invalid links block the save and name the row.
        var draft = CompanyNoteDraft()
        check(draft.problems == [.emptyThesis], "empty draft needs a thesis")
        draft.thesis = "  Cloud margin expansion funds AI capex without diluting search.  "
        draft.evidence = [.init(label: " 10-K ", url: " \(good[0]) "), .init(), .init(label: "Blog", url: "http://example.com/post")]
        draft.criteria = ["Cloud operating margin above 20% for two quarters", "  "]
        draft.questions = ["How much capex is leased?"]
        let badLink = draft.evidence[2]
        check(draft.problem(for: badLink) == .notHTTPS && draft.problems == [.link(badLink.id, .notHTTPS)], "invalid link named on its row")
        draft.evidence[2].url = "https://example.com/post"
        check(draft.problems.isEmpty, "valid draft has no problems")
        var long = draft; long.thesis = String(repeating: "x", count: CompanyNote.thesisLimit + 1)
        check(long.problems.contains(.longThesis), "thesis length limit")

        // Personal store: create, persist, relaunch, edit time.
        var personal = CompanyNotebookStore(kind: .personal, files: files, clock: clock)
        check(personal.notebook.notes.isEmpty && personal.warning == nil, "fresh notebook is empty")
        let created = personal.save(draft, identity: goog, companyName: "Alphabet Class C")!
        check(created.thesis == "Cloud margin expansion funds AI capex without diluting search.", "thesis trimmed")
        check(created.evidence.map(\.url) == [good[0], "https://example.com/post"] && created.evidence[0].label == "10-K", "links trimmed, blank row dropped, url kept exactly")
        check(created.criteria.count == 1 && created.createdAt == now && created.editedAt == now, "blank criterion dropped, times set")
        let bytes = try Data(contentsOf: files.url("company-notebook.json"))
        check(String(decoding: bytes, as: UTF8.self).contains(#""cik":"0001652044""#), "file stores the issuer number")
        check(!FileManager.default.fileExists(atPath: files.url("company-notebook-sample.json").path), "personal save does not create sample file")
        check(!FileManager.default.fileExists(atPath: files.url("reading-state.json").path), "notes don't touch reading state or saved Kea briefs")
        check(!ResearchFileStore.isManagedReadingName("company-notebook.json"), "existing reading reset does not cover notes (eraseAll does)")

        personal = CompanyNotebookStore(kind: .personal, files: files, clock: clock)
        check(personal.notebook.notes == [created], "note survives relaunch byte-for-byte")

        now += 3600
        var edit = CompanyNoteDraft(created)
        check(personal.save(edit, identity: goog, companyName: "x", replacing: created.id)?.editedAt == created.editedAt, "unchanged save keeps edit time")
        edit.questions.append("What is Waymo's burn?")
        let edited = personal.save(edit, identity: goog, companyName: "ignored", replacing: created.id)!
        check(edited.id == created.id && edited.createdAt == created.createdAt && edited.editedAt == now, "edit bumps only edit time")
        check(edited.companyName == "Alphabet Class C", "company name kept from creation")
        check(personal.save(edit, identity: googl, companyName: "Alphabet", replacing: created.id) == nil, "a note can't move to another ticker")
        check(personal.save(edit, identity: goog, companyName: "x", replacing: UUID()) == nil, "editing a missing note writes nothing")
        var moved = CompanyNoteDraft(edited)
        moved.questions = moved.criteria + moved.questions
        moved.criteria = []
        let later = now.addingTimeInterval(60)
        let movedNote = moved.note(identity: goog, companyName: "x", replacing: edited, now: later)!
        check(movedNote.editedAt == later, "moving a line between sections records the edit")
        moved.thesis += " Revised."
        check(moved.note(identity: goog, companyName: "x", replacing: movedNote, now: now)?.editedAt == later,
              "a backwards local clock keeps the latest edit time")

        // Alias identity: GOOG and GOOGL notes stay with their own ticker.
        now += 60
        var classA = CompanyNoteDraft(); classA.thesis = "Voting shares; same business."
        let aNote = personal.save(classA, identity: googl, companyName: "Alphabet Class A")!
        let other = CompanyNoteIdentity(symbol: "GOOG", cik: "0000000001")!
        now += 60
        var reused = CompanyNoteDraft(); reused.thesis = "Different issuer reusing the ticker."
        let otherNote = personal.save(reused, identity: other, companyName: "Other GOOG")!
        let book = personal.notebook
        check(book.notes(for: goog).map(\.id) == [created.id], "GOOG sees only its own note")
        check(book.notes(for: googl).map(\.id) == [aNote.id], "GOOGL sees only its own note")
        check(book.otherTickers(of: goog).map(\.id) == [aNote.id], "GOOG lists GOOGL note under the same issuer")
        check(book.otherTickers(of: googl).map(\.id) == [created.id], "GOOGL lists GOOG note under the same issuer")
        check(!book.notes(for: goog).contains { $0.id == otherNote.id } && !book.otherTickers(of: goog).contains { $0.id == otherNote.id }, "ticker reused by another issuer stays apart")
        check(book.notes(for: other).map(\.id) == [otherNote.id], "other issuer finds its own note")

        // Find notes: newest edit first, matches ticker, issuer, text and source.
        check(book.search("").map(\.id) == [otherNote.id, aNote.id, edited.id], "index sorted by most recent edit")
        check(book.search("waymo").map(\.id) == [edited.id], "search note text")
        check(book.search("sec.gov").map(\.id) == [edited.id], "search source addresses")
        check(Set(book.search("1652044").map(\.id)) == [aNote.id, edited.id], "search issuer number")
        check(book.search("googl").map(\.id) == [aNote.id], "search ticker")
        check(book.search("nothing here").isEmpty, "no false matches")

        // Remove.
        check(personal.remove(otherNote.id) && !personal.remove(otherNote.id), "remove once")
        personal = CompanyNotebookStore(kind: .personal, files: files, clock: clock)
        check(personal.notebook.notes.count == 2, "removal persists")

        // Sample notebook stays separate in both directions.
        let sample = CompanyNotebookStore(kind: .sample, files: files, clock: clock)
        check(sample.notebook.notes.isEmpty && sample.notebook.sample, "sample notebook starts empty")
        var sampleDraft = CompanyNoteDraft(); sampleDraft.thesis = "Fictional sample thesis."
        let sampleNote = sample.save(sampleDraft, identity: goog, companyName: "Alphabet Class C")!
        check(CompanyNotebookStore(kind: .personal, files: files, clock: clock).notebook.note(sampleNote.id) == nil, "sample note never shows in personal notebook")
        check(CompanyNotebookStore(kind: .sample, files: files, clock: clock).notebook.notes == [sampleNote], "sample note persists in its own file")
        check(!CompanyNotebookStore(kind: .sample, files: files, clock: clock).notebook.notes.contains { $0.id == created.id }, "personal note never shows in sample notebook")

        // A personal file copied over the sample slot is refused and left unchanged.
        let personalBytes = try Data(contentsOf: files.url("company-notebook.json"))
        try personalBytes.write(to: files.url("company-notebook-sample.json"))
        let mixed = CompanyNotebookStore(kind: .sample, files: files, clock: clock)
        check(mixed.notebook.notes.isEmpty && mixed.warning != nil, "wrong-kind file not loaded")
        check(mixed.save(sampleDraft, identity: goog, companyName: "x") == nil, "wrong-kind file blocks writes")
        let untouched = try Data(contentsOf: files.url("company-notebook-sample.json"))
        check(untouched == personalBytes, "wrong-kind file bytes unchanged")
        try mixed.eraseAll()
        check(mixed.warning == nil && mixed.save(sampleDraft, identity: goog, companyName: "x") != nil, "explicit erase recovers")

        // Corrupt or tampered files are moved aside, never overwritten.
        for corrupt in [Data([0xff, 0x00]),
                        Data(String(decoding: personalBytes, as: UTF8.self).replacingOccurrences(of: "Voting shares; same business.", with: "  Voting shares  ").utf8),
                        Data(String(decoding: personalBytes, as: UTF8.self).replacingOccurrences(of: #""version":1"#, with: #""version":2"#).utf8)] {
            try corrupt.write(to: files.url("company-notebook.json"))
            let recovered = CompanyNotebookStore(kind: .personal, files: files, clock: clock)
            check(recovered.notebook.notes.isEmpty && recovered.warning != nil, "unreadable notebook flagged")
            let kept = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("company-notebook.unreadable-") }
            let keptBytes = try kept.map { try Data(contentsOf: root.appendingPathComponent($0)) }
            check(keptBytes == [corrupt], "unreadable bytes preserved")
            for name in kept { try FileManager.default.removeItem(at: root.appendingPathComponent(name)) }
        }

        print("Company notebook checks passed: \(passed) assertions (identity, aliases, source links, persistence, edit time, search, sample separation, recovery).")
    }
}
