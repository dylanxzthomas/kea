import Foundation

// Root-owned Store/persistence are compiled as review inputs. All state below
// lives in explicit temporary directories; no real app/operator data is read.
@MainActor private final class ControlledOwner {
    var catalogs: [CheckedContinuation<[ResearchCompany], Error>] = []
    var lists: [(String, CheckedContinuation<OwnerDraftListResponse, Error>)] = []
    var details: [(String, String, CheckedContinuation<OwnerDraft, Error>)] = []
    var loaders: OwnerResearchLoaders {
        OwnerResearchLoaders(companies: {
            try await withCheckedThrowingContinuation { self.catalogs.append($0) }
        }, drafts: { symbol in
            try await withCheckedThrowingContinuation { self.lists.append((symbol, $0)) }
        }, draft: { symbol, id in
            try await withCheckedThrowingContinuation { self.details.append((symbol, id, $0)) }
        })
    }
}

@main struct OwnerStoreCheck {
    @MainActor static func main() async throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        func fixture(_ name: String) throws -> OwnerDraft {
            try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: input.appendingPathComponent(name+".json")))
        }
        let first = try fixture("draft"), second = try fixture("second-draft"), expiring = try fixture("expiring-draft")
        let listData = try Data(contentsOf: input.appendingPathComponent("drafts.json"))
        let listing = try ResearchJSON.decoder.decode(OwnerDraftListResponse.self, from: listData)
        let catalog = try ResearchJSON.decoder.decode(OwnerCompaniesResponse.self, from: Data(contentsOf:input.appendingPathComponent("companies.json")))
        let companies = catalog.companies.map(\.researchCompany)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-store-check-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        var clock = Date().addingTimeInterval(5)
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value,label); checks += 1 }
        func rejects(_ label: String, _ action: () throws -> Void) {
            do { try action(); preconditionFailure(label) } catch { checks += 1 }
        }
        func waitFor(_ predicate: () -> Bool) async throws {
            for _ in 0..<1000 { if predicate() { return }; try await Task.sleep(for:.milliseconds(1)) }
            preconditionFailure("Owner lifecycle transition did not complete")
        }
        func files(_ name: String) -> ResearchFileStore { ResearchFileStore(directory:root.appendingPathComponent(name)) }
        func store(_ files: ResearchFileStore, _ reader: ControlledOwner) -> OwnerResearchStore {
            OwnerResearchStore(files:files, now:{clock}, factory:{_,_ in reader.loaders})
        }
        let token = String(repeating:"c",count:64) // Test token only.
        let disk = files("normal"), reader = ControlledOwner(), owner = store(disk,reader)
        check(owner.connection == .disconnected && owner.saved.isEmpty, "New workspace is disconnected and unsaved")
        try owner.connect(address:"http://127.0.0.1:8788",sessionToken:token)
        try await waitFor { reader.catalogs.count == 1 }
        reader.catalogs[0].resume(returning:companies)
        try await waitFor { owner.isConnected }
        check(owner.companies == companies, "Authenticated catalog replaces initial directory")
        owner.loadDrafts(symbol:"NVDA")
        try await waitFor { reader.lists.count == 1 }
        reader.lists[0].1.resume(returning:listing)
        try await waitFor { owner.listings["NVDA"] != nil }
        check(owner.listings["NVDA"]?.inspectedAt == listing.inspectedAt && owner.loadingSymbols.isEmpty, "List retains exact inspection time")
        owner.loadDrafts(symbol:"NVDA")
        try await waitFor { reader.lists.count == 2 }
        reader.lists[1].1.resume(throwing:OwnerResearchError.offline)
        try await waitFor { owner.listErrors["NVDA"] != nil }
        check(owner.listings["NVDA"]?.inspectedAt == listing.inspectedAt && owner.listings["NVDA"]?.items == listing.items, "Failed refresh retains earlier list and clock")
        owner.loadDraft(symbol:"NVDA",versionID:first.versionId)
        try await waitFor { reader.details.count == 1 }
        reader.details[0].2.resume(returning:first)
        try await waitFor { owner.detailPhase == .loaded }
        check(owner.selectedDraft == first, "Selected detail loads exact independent draft")
        try owner.save(first)
        try owner.setAnchor("source:"+first.sources[0].id,for:first.versionId)
        try owner.save(first)
        check(owner.saved.count == 1 && owner.isSaved(first.versionId), "Duplicate save is idempotent")
        let stateBytes = try Data(contentsOf:disk.url("owner-saved.json"))
        let stateText = String(decoding:stateBytes,as:UTF8.self)
        check(!stateText.contains(token) && !stateText.contains("sessionToken") && !stateText.contains("http://127.0.0.1:8788"), "Saved bytes contain no token or connection configuration")
        check(!FileManager.default.fileExists(atPath:disk.url("reading-state.json").path) && !FileManager.default.fileExists(atPath:disk.url("feed-cache.json").path), "Private save never creates ordinary reviewed state/cache")
        let reopened = store(disk,ControlledOwner())
        check(reopened.saved.count == 1 && reopened.availableSavedDraft(first.versionId) == first, "Restart restores exact owner wrapper without a connection")
        check(reopened.saved[0].anchor == "source:"+first.sources[0].id && reopened.saved[0].draft.reviewStatus == "not_verified" && reopened.saved[0].draft.publicationStatus == "unpublished", "Anchor and unreviewed/unpublished status survive restart")
        check(!reopened.saved[0].draft.sources[0].permissions.excerptDisplay && !reopened.saved[0].draft.sources[0].permissions.derivativeDisplay && !reopened.saved[0].draft.unknowns.isEmpty, "False rights flags, unknowns and comparison evidence survive save")
        check(reopened.saved[0].draft.comparisons == first.comparisons && reopened.saved[0].draft.provenance == first.provenance, "Exact calculations and provenance survive restart")

        owner.loadDraft(symbol:"NVDA",versionID:second.versionId)
        check(owner.selectedDraft == nil && owner.requestedDraftID == second.versionId && owner.detailPhase == .loading, "New version clears old detail synchronously")
        try await waitFor { reader.details.count == 2 }
        owner.loadDraft(symbol:"NVDA",versionID:first.versionId)
        try await waitFor { reader.details.count == 3 }
        reader.details[1].2.resume(returning:second)
        try await Task.sleep(for:.milliseconds(15))
        check(owner.selectedDraft == nil && owner.requestedDraftID == first.versionId, "Late other-version response cannot flash selected detail")
        reader.details[2].2.resume(returning:first)
        try await waitFor { owner.detailPhase == .loaded }
        owner.loadDraft(symbol:"NVDA",versionID:second.versionId)
        try await waitFor { reader.details.count == 4 }
        reader.details[3].2.resume(throwing:OwnerResearchError.draftUnavailable)
        try await waitFor { if case .failed = owner.detailPhase { return true }; return false }
        check(owner.selectedDraft == nil && owner.saved[0].draft == first, "Detail failure does not replace saved original with stale selected content")

        owner.loadDrafts(symbol:"NVDA")
        owner.loadDraft(symbol:"NVDA",versionID:second.versionId)
        try await waitFor { reader.lists.count == 3 && reader.details.count == 5 }
        owner.disconnect()
        reader.lists[2].1.resume(returning:listing)
        reader.details[4].2.resume(returning:second)
        try await Task.sleep(for:.milliseconds(15))
        check(owner.connection == .disconnected && owner.listings.isEmpty && owner.selectedDraft == nil && owner.loadingSymbols.isEmpty, "Disconnect rejects late lists/details and clears connected content")
        let afterDisconnect = try Data(contentsOf:disk.url("owner-saved.json"))
        check(owner.saved[0].draft == first && afterDisconnect == stateBytes, "Disconnect preserves independent saved bytes")

        // Catalog/session races deliberately ignore Task cancellation.
        let raceReader = ControlledOwner(), racing = store(files("race"),raceReader)
        try racing.connect(address:"http://127.0.0.1:8788",sessionToken:token)
        try await waitFor { raceReader.catalogs.count == 1 }
        try racing.connect(address:"http://127.0.0.1:8789",sessionToken:token)
        try await waitFor { raceReader.catalogs.count == 2 }
        raceReader.catalogs[1].resume(returning:companies)
        try await waitFor { racing.isConnected }
        raceReader.catalogs[0].resume(returning:[ResearchCompany(symbol:"OLD",name:"Fictional obsolete directory",cik:"0000000001")])
        try await Task.sleep(for:.milliseconds(15))
        check(racing.server == "http://127.0.0.1:8789" && !racing.companies.contains { $0.symbol == "OLD" }, "Old-session directory cannot replace current identity")
        racing.disconnect()
        try racing.connect(address:"http://127.0.0.1:8788",sessionToken:token)
        try await waitFor { raceReader.catalogs.count == 3 }
        racing.disconnect()
        raceReader.catalogs[2].resume(returning:companies)
        try await Task.sleep(for:.milliseconds(15))
        check(racing.connection == .disconnected && racing.companies == ResearchCompany.initial, "Late catalog after disconnect cannot reconnect workspace")

        // Authored wrapper-only aliases share this fictional issuer/version, as real
        // GOOG/GOOGL responses share an issuer version. These are not Alphabet figures.
        func aliasWrapper(_ symbol: String) throws -> OwnerDraft {
            var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(first)) as! [String:Any]
            var company = object["company"] as! [String:Any]
            company["symbol"] = symbol
            object["company"] = company
            let result = try JSONDecoder().decode(OwnerDraft.self,from:JSONSerialization.data(withJSONObject:object))
            try OwnerResearchValidator.validate(result,expectedSymbol:symbol,expectedVersionID:first.versionId,now:clock)
            return result
        }
        let classA = try aliasWrapper("GOOGL"), classC = try aliasWrapper("GOOG")
        let aliasReader = ControlledOwner(), aliases = store(files("alias-request"),aliasReader)
        check(aliases.requestedDraftID == nil && aliases.requestedDraftSymbol == nil, "New store has no foreground request identity")
        try aliases.connect(address:"http://127.0.0.1:8788",sessionToken:token)
        try await waitFor { aliasReader.catalogs.count == 1 }
        aliasReader.catalogs[0].resume(returning:companies)
        try await waitFor { aliases.isConnected }
        aliases.loadDraft(symbol:"GOOGL",versionID:first.versionId)
        check(aliases.requestedDraftSymbol == "GOOGL" && aliases.requestedDraftID == first.versionId && aliases.detailPhase == .loading,
              "Symbol and version are available synchronously before the first alias request runs")
        try await waitFor { aliasReader.details.count == 1 }
        aliases.loadDraft(symbol:"GOOG",versionID:first.versionId)
        check(aliases.requestedDraftSymbol == "GOOG" && aliases.requestedDraftID == first.versionId && aliases.selectedDraft == nil && aliases.detailPhase == .loading,
              "Same-version alias switch replaces the complete pending request identity")
        try await waitFor { aliasReader.details.count == 2 }
        check(aliasReader.details[0].0 == "GOOGL" && aliasReader.details[1].0 == "GOOG" && aliasReader.details[0].1 == aliasReader.details[1].1,
              "Both exact alias requests reach the loader, despite equal issuer-level version IDs")
        aliasReader.details[0].2.resume(returning:classA) // Transport deliberately ignores cancellation.
        try await Task.sleep(for:.milliseconds(15))
        check(aliases.selectedDraft == nil && aliases.detailPhase == .loading && aliases.requestedDraftSymbol == "GOOG",
              "Cancelled alias success cannot replace the current pending symbol or content")
        aliasReader.details[1].2.resume(returning:classC)
        try await waitFor { aliases.detailPhase == .loaded }
        check(aliases.selectedDraft == classC && aliases.requestedDraftSymbol == "GOOG" && aliases.requestedDraftID == classC.versionId,
              "Current same-version alias loads its exact requested wrapper")
        aliases.loadDraft(symbol:"GOOGL",versionID:first.versionId)
        try await waitFor { aliasReader.details.count == 3 }
        aliases.loadDraft(symbol:"GOOG",versionID:first.versionId)
        try await waitFor { aliasReader.details.count == 4 }
        aliasReader.details[3].2.resume(returning:classC)
        try await waitFor { aliases.detailPhase == .loaded }
        aliasReader.details[2].2.resume(throwing:OwnerResearchError.offline)
        try await Task.sleep(for:.milliseconds(15))
        check(aliases.detailPhase == .loaded && aliases.selectedDraft == classC && aliases.requestedDraftSymbol == "GOOG",
              "Cancelled alias failure cannot replace the current loaded wrapper or phase")
        aliases.loadDraft(symbol:"GOOGL",versionID:first.versionId)
        try await waitFor { aliasReader.details.count == 5 }
        aliases.disconnect()
        check(aliases.requestedDraftSymbol == nil && aliases.requestedDraftID == nil && aliases.selectedDraft == nil && aliases.detailPhase == .idle,
              "Disconnect clears both parts of foreground identity and visible content")
        aliasReader.details[4].2.resume(returning:classA)
        try await Task.sleep(for:.milliseconds(15))
        check(aliases.requestedDraftSymbol == nil && aliases.requestedDraftID == nil && aliases.selectedDraft == nil && aliases.detailPhase == .idle,
              "Late alias completion after disconnect cannot restore request identity or content")

        let resumeDisk = files("resume-selection"), resumeStore = store(resumeDisk,ControlledOwner())
        try resumeStore.save(first)
        try resumeStore.setAnchor("facts",for:first.versionId)
        try resumeStore.save(second)
        check(resumeStore.resumable?.id == second.versionId && resumeStore.resumable?.anchor == nil,
              "Newest readable save at top wins over an older save with an anchor")
        try resumeStore.setAnchor("interpretation",for:second.versionId)
        check(resumeStore.resumable?.id == second.versionId, "Adding a position keeps the newest save selected")
        try resumeStore.setAnchor(nil,for:second.versionId)
        check(resumeStore.resumable?.id == second.versionId && resumeStore.resumable?.draft == second,
              "Clearing the newest anchor does not select older research or rewrite its draft")
        let resumeRestart = store(resumeDisk,ControlledOwner())
        check(resumeRestart.resumable?.id == second.versionId && resumeRestart.resumable?.anchor == nil,
              "Newest top-position selection survives disconnected restart")

        let expiryDisk = files("expiry"), expiryStore = store(expiryDisk,ControlledOwner())
        try expiryStore.save(expiring)
        let expiryBytes = try Data(contentsOf:expiryDisk.url("owner-saved.json"))
        check(expiryStore.availableSavedDraft(expiring.versionId) == expiring, "Unexpired saved owner draft is available")
        let originalClock = clock
        clock = ISO8601DateFormatter().date(from:expiring.sources[0].permissions.expiresAt!)!.addingTimeInterval(1)
        check(expiryStore.availableSavedDraft(expiring.versionId) == nil && expiryStore.saved.count == 1, "Expiry withholds full text without deleting saved metadata")
        check(expiryStore.resumable == nil, "Unavailable expired source text is not offered as Continue")
        let expiredRestart = store(expiryDisk,ControlledOwner())
        check(expiredRestart.saved.count == 1 && expiredRestart.availableSavedDraft(expiring.versionId) == nil, "Expired snapshot survives restart but stays unavailable")
        check(try Data(contentsOf:expiryDisk.url("owner-saved.json")) == expiryBytes, "Expiry never rewrites/deletes saved bytes")
        clock = originalClock

        for (name, original) in [("corrupt",Data("{broken private original".utf8)),("future",Data("{\"version\":999,\"saved\":[]}".utf8))] {
            let recovery = files(name)
            try FileManager.default.createDirectory(at:recovery.directory,withIntermediateDirectories:true)
            try original.write(to:recovery.url("owner-saved.json"))
            let recovered = store(recovery,ControlledOwner())
            let copies = try FileManager.default.contentsOfDirectory(at:recovery.directory,includingPropertiesForKeys:nil)
            check(recovered.saved.isEmpty && recovered.persistenceWarning != nil, "Corrupt/future envelope surfaces recovery status")
            let preserved = try Data(contentsOf:copies[0])
            check(copies.count == 1 && copies[0].lastPathComponent.hasPrefix("owner-saved.unreadable-") && preserved == original, "Corrupt/future original bytes are preserved exactly")
        }

        let failDisk = files("write-failure"), failing = store(failDisk,ControlledOwner())
        try failing.save(first)
        let before = failing.saved
        try FileManager.default.moveItem(at:failDisk.url("owner-saved.json"),to:failDisk.url("owner-saved.test-backup.json"))
        try FileManager.default.createDirectory(at:failDisk.url("owner-saved.json"),withIntermediateDirectories:false)
        rejects("Failed save reports failure") { try failing.save(second) }
        check(failing.saved == before && failing.persistenceWarning != nil, "Failed write does not mutate saved memory")
        rejects("Failed anchor write reports failure") { try failing.setAnchor("new",for:first.versionId) }
        check(failing.saved == before, "Failed anchor write preserves original anchor")

        // Test the newly added bootstrap parser before any loader/network work.
        let bootstrapReader = ControlledOwner()
        var factoryCalls = 0
        let bootstrapStore = OwnerResearchStore(files:files("bootstrap"),now:{clock},factory:{ address, credential in
            factoryCalls += 1
            precondition(address == "http://127.0.0.1:8788" && credential == token)
            return bootstrapReader.loaders
        })
        let bootstrapObject: [String:Any] = ["schema":"private-owner-session-v1", "address":"http://127.0.0.1:8788", "session_token":token]
        let bootstrap = try JSONSerialization.data(withJSONObject:bootstrapObject)
        for bad in [Data(),Data("{bad".utf8),Data("[]".utf8),Data("null".utf8),Data(repeating:32,count:4097)] {
            rejects("Malformed/oversized bootstrap refuses") { try bootstrapStore.connect(bootstrapData:bad) }
        }
        var oversizedBootstrap = bootstrap
        oversizedBootstrap.append(Data(repeating:32,count:4097-oversizedBootstrap.count))
        rejects("Valid JSON at 4097 bytes refuses before constructing client") { try bootstrapStore.connect(bootstrapData:oversizedBootstrap) }
        for change in ["schema", "address", "session_token", "extra"] {
            var object = bootstrapObject
            if change == "extra" { object["extra"] = true } else { object.removeValue(forKey:change) }
            let bad = try JSONSerialization.data(withJSONObject:object)
            rejects("Bootstrap requires exact closed keys") { try bootstrapStore.connect(bootstrapData:bad) }
        }
        for (key, value) in [("schema",false as Any),("address",42 as Any),("session_token",NSNull())] {
            var object = bootstrapObject; object[key] = value
            let bad = try JSONSerialization.data(withJSONObject:object)
            rejects("Bootstrap values require exact types") { try bootstrapStore.connect(bootstrapData:bad) }
        }
        check(factoryCalls == 0 && bootstrapStore.connection == .disconnected, "Invalid bootstrap never constructs a client or changes connection")
        var padded = bootstrap
        padded.append(Data(repeating:32,count:4096-padded.count))
        try bootstrapStore.connect(bootstrapData:padded)
        try await waitFor { bootstrapReader.catalogs.count == 1 }
        bootstrapReader.catalogs[0].resume(returning:companies)
        try await waitFor { bootstrapStore.isConnected }
        check(factoryCalls == 1, "Exact 4KB bootstrap accepts without a file or token persistence")
        bootstrapStore.disconnect()
        let production = OwnerResearchStore(files:files("bootstrap-production"),now:{clock})
        for invalidToken in ["", "short",String(repeating:"x",count:64),String(repeating:"a",count:63),String(repeating:"a",count:65)] {
            var object = bootstrapObject; object["session_token"] = invalidToken
            let bad = try JSONSerialization.data(withJSONObject:object)
            rejects("Production client rejects invalid bootstrap tokens before HTTP") { try production.connect(bootstrapData:bad) }
        }
        check(production.connection == .disconnected, "Invalid production token never starts authentication")

        // Regression: the shared ISO date strategy loses the .500 save time.
        // With an inspectedAt .250 in the same second, a coarse restore would
        // make the save appear older than inspection and quarantine valid data.
        let clockBeforeFractionalCheck = clock
        let wholeSecond = floor(clock.timeIntervalSince1970) - 2
        let fractionalSavedAt = Date(timeIntervalSince1970:wholeSecond + 0.500)
        let fractionalInspectedAt = Date(timeIntervalSince1970:wholeSecond + 0.250)
        let preciseFormatter = ISO8601DateFormatter()
        preciseFormatter.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        var fractionalJSON = try JSONSerialization.jsonObject(with:JSONEncoder().encode(first)) as! [String:Any]
        fractionalJSON["inspectedAt"] = preciseFormatter.string(from:fractionalInspectedAt)
        let fractionalDraft = try JSONDecoder().decode(OwnerDraft.self,from:JSONSerialization.data(withJSONObject:fractionalJSON))
        clock = fractionalSavedAt
        let fractionalFiles = files("fractional-save"), fractionalStore = store(fractionalFiles,ControlledOwner())
        try fractionalStore.save(fractionalDraft)
        check(fractionalStore.saved[0].savedAt == fractionalSavedAt, "Same-second .250 inspection and .500 save is accepted without rounding")
        let fractionalRestart = store(fractionalFiles,ControlledOwner())
        check(fractionalRestart.saved.count == 1 && fractionalRestart.persistenceWarning == nil, "Fractional save restarts without false unreadable quarantine")
        check(fractionalRestart.saved[0].savedAt == fractionalSavedAt && fractionalRestart.availableSavedDraft(first.versionId) == fractionalDraft, "Exact .500 timestamp and .250 inspection survive save/restart")
        let fractionalBytes = try Data(contentsOf:fractionalFiles.url("owner-saved.json"))
        let fractionalState = try JSONSerialization.jsonObject(with:fractionalBytes) as! [String:Any]
        let fractionalSnapshots = fractionalState["saved"] as! [[String:Any]]
        check(fractionalState["version"] as? Int == 2 && fractionalSnapshots[0]["savedAt"] as? Double == fractionalSavedAt.timeIntervalSince1970, "Version2 stores precise numeric save time independent of shared ISO encoder")
        check(try FileManager.default.contentsOfDirectory(atPath:fractionalFiles.directory.path).count == 1, "Successful fractional restore creates no recovery copy")
        clock = clockBeforeFractionalCheck

        // An actually valid legacy v1 file uses its old ISO date representation.
        // Keep its time as recorded, then migrate to v2 on the next real write.
        let legacyFiles = files("legacy-v1")
        try FileManager.default.createDirectory(at:legacyFiles.directory,withIntermediateDirectories:true)
        let legacyTime = Date(timeIntervalSince1970:floor(clock.timeIntervalSince1970))
        let legacyFormatter = ISO8601DateFormatter()
        let firstJSON = try JSONSerialization.jsonObject(with:JSONEncoder().encode(first))
        let legacyState: [String:Any] = ["version":1,"saved":[["draft":firstJSON,"savedAt":legacyFormatter.string(from:legacyTime),"anchor":"legacy-source"]]]
        try JSONSerialization.data(withJSONObject:legacyState).write(to:legacyFiles.url("owner-saved.json"))
        let legacyStore = store(legacyFiles,ControlledOwner())
        check(legacyStore.saved.count == 1 && legacyStore.saved[0].savedAt == legacyTime && legacyStore.saved[0].anchor == "legacy-source", "Version1 ISO saved state loads without inventing lost fractional precision")
        check(legacyStore.availableSavedDraft(first.versionId) == first && legacyStore.persistenceWarning == nil, "Legacy draft preserves private wrapper and remains available")
        try legacyStore.save(second)
        let migratedState = try JSONSerialization.jsonObject(with:Data(contentsOf:legacyFiles.url("owner-saved.json"))) as! [String:Any]
        let migratedSnapshots = migratedState["saved"] as! [[String:Any]]
        check(migratedState["version"] as? Int == 2 && migratedSnapshots.count == 2 && migratedSnapshots.allSatisfy { $0["savedAt"] is NSNumber }, "Next private write migrates valid legacy state to numeric version2")
        let migratedRestart = store(legacyFiles,ControlledOwner())
        check(migratedRestart.saved.count == 2 && migratedRestart.savedSnapshot(first.versionId)?.savedAt == legacyTime && migratedRestart.availableSavedDraft(second.versionId) == second, "Migrated legacy and new snapshots both survive restart exactly")

        print("PASS: \(checks) private owner Store/persistence lifecycle checks; temporary files and controlled continuations only.")
    }
}
