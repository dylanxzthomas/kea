import Foundation

// Authored metadata/owner fixtures and temporary files only. No real app data,
// credentials, network, providers, sources or review/publication receipts.
@main struct OwnerReturnCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let bytes = try Data(contentsOf: input.appendingPathComponent("draft.json"))
        let original = try ResearchJSON.decoder.decode(OwnerDraft.self, from: bytes)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-return-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        func settle() async { for _ in 0..<50 { await Task.yield() } }
        let formatter = ISO8601DateFormatter()
        let base = ResearchDate.parse(original.provenance.completedAt)!
        let clock = Date().addingTimeInterval(3_600)
        func draft(_ version: Int, event: Int = 1, offset: TimeInterval = 0) throws -> OwnerDraft {
            var value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
            value["version_id"] = "research:" + String(format: "%064x", version)
            value["event_id"] = "sec:" + original.company.cik + ":0001045810-26-" + String(format: "%06d", event)
            value["inspected_at"] = formatter.string(from: clock)
            var provenance = value["provenance"] as! [String: Any]
            provenance["completed_at"] = formatter.string(from: base.addingTimeInterval(offset))
            value["provenance"] = provenance
            return try ResearchJSON.decoder.decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: value))
        }
        func summary(_ value: OwnerDraft) throws -> OwnerDraftSummary {
            try ResearchJSON.decoder.decode(OwnerDraftSummary.self, from: JSONSerialization.data(withJSONObject: [
                "version_id": value.versionId, "event_id": value.eventId, "title": value.draft.title,
                "generated_at": value.provenance.completedAt, "state": "review_required"]))
        }
        func listing(_ value: OwnerDraft) throws -> OwnerDraftListResponse {
            try ResearchJSON.decoder.decode(OwnerDraftListResponse.self, from: JSONSerialization.data(withJSONObject: [
                "schema_version": "owner-drafts-v1", "symbol": value.company.symbol,
                "inspected_at": formatter.string(from: clock), "has_more": false, "warnings": ["Authored private fixture"],
                "items": [["version_id": value.versionId, "event_id": value.eventId, "title": value.draft.title,
                           "generated_at": value.provenance.completedAt, "state": "review_required"]]]))
        }
        func files(_ name: String) -> ResearchFileStore { .init(directory: root.appendingPathComponent(name)) }
        func object(_ files: ResearchFileStore) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: Data(contentsOf: files.url(OwnerReturnLedger.filename))) as! [String: Any]
        }
        func status(_ ledger: OwnerReturnLedger, _ value: OwnerDraft, _ origin: String = "http://127.0.0.1:8788") throws -> OwnerReturnLedger.Assessment {
            ledger.assessment(origin: origin, companyID: value.company.cik, summary: try summary(value))
        }
        let origin = "http://127.0.0.1:8788"
        let disk = files("main"), first = try draft(1), laterSame = try draft(2, offset: 10), laterOther = try draft(3, event: 2, offset: 20)
        let ledger = OwnerReturnLedger(files: disk, now: { clock })
        check(ledger.warning == nil && !FileManager.default.fileExists(atPath: disk.url(OwnerReturnLedger.filename).path), "No file written on initial read-marker load")
        check(try status(ledger, first) == .firstReady, "First visit says research ready, never new")
        check(ledger.markRead(first, origin: origin), "Actually read verified draft creates a marker")
        check(try status(ledger, first) == .seen, "Same version is seen")
        check(try status(ledger, laterSame) == .sameFiling, "Later generation from same event is a new draft, not a new filing")
        check(try status(ledger, laterOther) == .differentFiling, "Later generation from a different event is different-filing research")
        let reopened = OwnerReturnLedger(files: disk, now: { clock })
        check(try status(reopened, first) == .seen, "Read marker survives ledger restart")
        check(try status(reopened, first, "http://localhost:8788") == .firstReady, "Different canonical server origin has an independent baseline")
        check(try status(reopened, first, origin + "/") == .unavailable, "Noncanonical ledger namespaces cannot alias a canonical origin")
        let sameClock = try draft(4)
        check(try status(reopened, sameClock) == .olderOrUncertain, "Different ID at equal generation time is not claimed to be newer")
        check(reopened.markRead(laterOther, origin: origin), "Newer read advances highest generation")
        let beforeOld = try Data(contentsOf: disk.url(OwnerReturnLedger.filename))
        check(reopened.markRead(first, origin: origin), "Old already-seen save remains readable")
        check(try Data(contentsOf: disk.url(OwnerReturnLedger.filename)) == beforeOld, "Old saved reopen does not change highest baseline or original read clocks")
        let nextSame = try draft(5, event: 2, offset: 30)
        check(try status(reopened, nextSame) == .sameFiling, "Old save cannot regress current filing baseline")
        check(try status(reopened, laterSame) == .olderOrUncertain, "An unread older generation cannot resurrect a new badge")
        for index in 6..<18 { check(reopened.markRead(try draft(index, event: 2, offset: Double(index * 10)), origin: origin), "Authored newer read retained") }
        let bounded = try object(disk)
        let origins = bounded["origins"] as! [[String: Any]]
        let company = (origins[0]["companies"] as! [[String: Any]])[0]
        check((company["seen"] as! [Any]).count == 8, "Seen versions bounded at eight while highest is retained")
        check(reopened.markRead(first, origin: origin), "Reopening an evicted older ID is harmless")
        check(try status(reopened, laterSame) == .olderOrUncertain, "Evicted old-version reopen still cannot resurrect updates")
        let written = String(data: try Data(contentsOf: disk.url(OwnerReturnLedger.filename)), encoding: .utf8)!
        for prohibited in ["excerpt", "packetHash", "sourceVersion", "question", "token", "measuredCost", "title"] {
            check(!written.contains("\"" + prohibited + "\""), "Ledger contains no \(prohibited) field")
        }

        // Origin and company bounds, from authored metadata only.
        let originDisk = files("origins"), originLedger = OwnerReturnLedger(files: originDisk, now: { clock })
        for index in 0..<9 { check(originLedger.markRead(first, origin: "https://owner-\(index).invalid"), "Explicit authored origin marker") }
        check((try object(originDisk)["origins"] as! [Any]).count == 8, "At most eight origins persisted")
        check(try status(originLedger, first, "https://owner-8.invalid") == .seen, "The current marked origin is retained at the bound even with tied read clocks")
        var hundred = try object(disk)
        var authoredOrigins = hundred["origins"] as! [[String: Any]]
        let template = (authoredOrigins[0]["companies"] as! [[String: Any]])[0]
        var companies: [[String: Any]] = []
        for index in 1...100 {
            var item = template
            let cik = String(format: "%010d", index)
            item["companyID"] = cik
            func rebound(_ raw: [String: Any]) -> [String: Any] {
                var read = raw; read["eventID"] = "sec:\(cik):0000000001-26-000001"; return read
            }
            item["highest"] = rebound(item["highest"] as! [String: Any])
            item["seen"] = (item["seen"] as! [[String: Any]]).map(rebound)
            companies.append(item)
        }
        authoredOrigins[0]["companies"] = companies; hundred["origins"] = authoredOrigins
        let companyDisk = files("companies")
        try FileManager.default.createDirectory(at: companyDisk.directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: hundred).write(to: companyDisk.url(OwnerReturnLedger.filename))
        let companyLedger = OwnerReturnLedger(files: companyDisk, now: { clock })
        check(companyLedger.warning == nil, "One hundred valid authored issuer records accepted")
        check(companyLedger.markRead(first, origin: origin), "An actual authored reader marker can replace an oldest bounded issuer")
        let afterCompanies = (try object(companyDisk)["origins"] as! [[String: Any]])[0]["companies"] as! [Any]
        check(afterCompanies.count == 100, "At most one hundred companies per origin retained")
        check(try status(companyLedger, first) == .seen, "The current marked issuer is retained at a tied-clock bound")

        // Malformed/newer records stay exactly in place, never overwritten by a
        // valid reader open. Each case has its own temporary authored file.
        let good = try object(disk)
        var future = good; future["schema"] = "owner-return-v99"
        var unknown = good; unknown["source_body"] = "Authored invalid field"
        var tooMany = hundred
        var tooManyOrigins = tooMany["origins"] as! [[String: Any]]
        tooManyOrigins[0]["companies"] = companies + [companies[0]]; tooMany["origins"] = tooManyOrigins
        var badHighest = good
        var bhOrigins = badHighest["origins"] as! [[String: Any]], bhCompanies = bhOrigins[0]["companies"] as! [[String: Any]]
        var bhRecord = bhCompanies[0]["highest"] as! [String: Any]; bhRecord["generatedAt"] = "invalid"
        bhCompanies[0]["highest"] = bhRecord; bhOrigins[0]["companies"] = bhCompanies; badHighest["origins"] = bhOrigins
        let badCases = [Data("not JSON".utf8), try JSONSerialization.data(withJSONObject: future),
                        try JSONSerialization.data(withJSONObject: unknown), try JSONSerialization.data(withJSONObject: tooMany),
                        try JSONSerialization.data(withJSONObject: badHighest), Data(repeating: 32, count: 4_000_001)]
        for (index, data) in badCases.enumerated() {
            let badDisk = files("bad-\(index)")
            try FileManager.default.createDirectory(at: badDisk.directory, withIntermediateDirectories: true)
            try data.write(to: badDisk.url(OwnerReturnLedger.filename))
            let badLedger = OwnerReturnLedger(files: badDisk, now: { clock })
            let badStatus = try status(badLedger, first)
            check(badLedger.warning != nil && badStatus == .unavailable, "Bad/newer/overbound file does not invent a first/quiet baseline")
            check(!badLedger.markRead(first, origin: origin), "Writing is blocked when existing metadata is unreadable")
            check(try Data(contentsOf: badDisk.url(OwnerReturnLedger.filename)) == data, "Original unreadable file remains byte-for-byte in place")
        }
        let replacedDisk = files("replaced")
        let replacedLedger = OwnerReturnLedger(files: replacedDisk, now: { clock })
        check(replacedLedger.markRead(first, origin: origin), "Authored initial metadata for stale-instance case")
        let external = try JSONSerialization.data(withJSONObject: future)
        try external.write(to: replacedDisk.url(OwnerReturnLedger.filename))
        check(!replacedLedger.markRead(laterOther, origin: origin), "A stale instance cannot overwrite a later externally changed file")
        check(try Data(contentsOf: replacedDisk.url(OwnerReturnLedger.filename)) == external, "After-load newer-schema replacement remains byte-exact")
        check(try status(replacedLedger, first) == .unavailable, "Changed-file recovery does not claim quiet from a discarded baseline")

        // Store integration: directory/list/desk prefetch do not mark read. A
        // reader mark requires a current exact server binding; offline saved or
        // newly connected foreign-origin reads cannot acquire a guessed origin.
        let storeDisk = files("store")
        var failList = false
        let listValue = try listing(first)
        let owner = OwnerResearchStore(files: storeDisk, now: { clock }, factory: { _, _ in
            OwnerResearchLoaders(companies: { [first.company.researchCompany] }, drafts: { _ in
                if failList { throw OwnerResearchError.offline }; return listValue
            }, draft: { _, _ in first })
        })
        try owner.connect(address: origin + "/", sessionToken: String(repeating: "c", count: 64)); await settle()
        check(owner.returnOrigin == origin && owner.isConnected, "Only accepted explicit connection supplies canonical metadata origin")
        owner.markReturnRead(first)
        check(!FileManager.default.fileExists(atPath: storeDisk.url(OwnerReturnLedger.filename).path), "No guessed origin binding before list/foreground verification")
        owner.loadDrafts(symbol: first.company.symbol); await settle()
        _ = try await owner.readDraftForDesk(symbol: first.company.symbol, versionID: first.versionId)
        check(!FileManager.default.fileExists(atPath: storeDisk.url(OwnerReturnLedger.filename).path), "List loading and desk prefetch are not actual reader opens")
        owner.markReturnRead(first)
        check(try status(owner.returnLedger, first) == .seen, "Explicit actual-reader mark with exact list binding succeeds")
        let storeBefore = try Data(contentsOf: storeDisk.url(OwnerReturnLedger.filename))
        failList = true; owner.loadDrafts(symbol: first.company.symbol); await settle()
        let afterFailure = try status(owner.returnLedger, laterSame)
        check(owner.listErrors[first.company.symbol] != nil && afterFailure == .sameFiling,
              "Failed refresh preserves the read baseline; no quiet/reset is inferred")
        owner.disconnect(); owner.markReturnRead(first)
        let afterOffline = try Data(contentsOf: storeDisk.url(OwnerReturnLedger.filename))
        check(owner.returnOrigin == nil && afterOffline == storeBefore,
              "Offline saved reopen/disconnect does not change origin-scoped read markers")
        try owner.connect(address: "http://localhost:8788", sessionToken: String(repeating: "d", count: 64)); await settle()
        owner.markReturnRead(first)
        check(try Data(contentsOf: storeDisk.url(OwnerReturnLedger.filename)) == storeBefore, "Foreign connection cannot assign old save origin without its own verification")
        check(try status(owner.returnLedger, first, "http://localhost:8788") == .firstReady, "New server origin has no fabricated seen state")
        owner.disconnect()
        print("PASS: \(checks) private return-ledger/store checks; authored metadata and temporary files, no source/model/network/user data.")
    }
}
