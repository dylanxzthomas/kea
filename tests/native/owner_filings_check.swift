import Foundation
import Combine

// Authored metadata only; no actual company filing/source, credential or network call.
private let registry = ResearchCompany.initial + [.init(symbol:"GOOGL",name:"Authored alias registry entry",cik:"0001652044")]
private let started = "2026-11-19T23:00:00Z", retrieved = "2026-11-19T23:00:01Z", completed = "2026-11-19T23:00:02Z"
private let clock = Date(timeIntervalSince1970:1_795_132_800) // 2026-11-20 UTC, after fixture clocks.

private func object(_ symbols:[String], ids:[String:[Int]] = [:], failed:Set<String> = [], origin:String = "network") throws -> [String:Any] {
    let groups = try OwnerFilingCheckValidator.groups(symbols:symbols,companies:registry)
    var results:[[String:Any]] = [], baseline:[String:[String]] = [:]
    for group in groups {
        let bad = failed.contains(group.cik)
        let numbers = ids[group.cik] ?? [1]
        let accessions = numbers.map { String(format:"0000000000-26-%06d",$0) }
        let identifiers = accessions.map { "sec:\(group.cik):\($0)" }
        let items = zip(identifiers,accessions).map { id,accession -> [String:Any] in
            ["filing_id":id,"form":"8-K","published_at":"2026-01-02",
             "primary_url":"https://www.sec.gov/Archives/edgar/data/\(UInt64(group.cik)!)/\(accession.replacingOccurrences(of:"-",with:""))/fictional.htm"]
        }
        results.append(["company_cik":group.cik,"symbols":group.symbols,"status":bad ? "failed":"unseen",
                        "attempt_started_at":started,"attempt_completed_at":completed,
                        "metadata_retrieved_at":bad ? NSNull():retrieved,"acquisition":bad ? "unavailable":origin,
                        "source_checked_at":!bad && origin == "network" ? retrieved:NSNull(),
                        "cached_retrieved_at":!bad && origin == "cached_snapshot" ? retrieved:NSNull(),
                        "items":bad ? []:items,"current_filing_ids":bad ? []:identifiers,
                        "has_more":bad ? NSNull():false,"error_code":bad ? "metadata_unavailable_or_invalid":NSNull()])
        if !bad { baseline[group.cik] = identifiers }
    }
    return ["schema":"sec-disclosure-check-v1","scope":"at_most_100_supported_recent_filings_per_issuer","results":results,
            "next_baseline":["schema":"sec-disclosure-baseline-v1","issuers":baseline],
            "permissions":["basis":"Authored metadata fixture only; no actual source/rights claim.","model_use":false,"excerpt_display":false,"derivative_display":false],
            "warnings":["Bounded metadata only; not monitoring, news, source bodies or research. Baseline is not persisted."]]
}
private func decode(_ object:[String:Any]) throws -> OwnerFilingCheckReceipt {
    try ResearchJSON.decoder.decode(OwnerFilingCheckReceipt.self,from:JSONSerialization.data(withJSONObject:object))
}
@MainActor private final class ControlledChecks {
    var calls:[([String],CheckedContinuation<OwnerFilingCheckReceipt,Error>)] = []
    func read(_ symbols:[String]) async throws -> OwnerFilingCheckReceipt {
        try await withCheckedThrowingContinuation { calls.append((symbols,$0)) }
    }
}
private final class FilingHTTP: URLProtocol {
    static var data = Data(), captured:[URLRequest] = []
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.captured.append(request)
        let response = HTTPURLResponse(url:request.url!,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Self.data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct OwnerFilingsCheck {
    @MainActor static func main() async throws {
        var checks = 0
        func check(_ ok:Bool,_ label:String) { precondition(ok,label); checks += 1 }
        func waitFor(_ predicate:()->Bool) async throws {
            for _ in 0..<1200 { if predicate() { return }; try await Task.sleep(for:.milliseconds(2)) }
            preconditionFailure("Filing fixture transition did not complete")
        }
        func accepts(_ json:[String:Any],symbols:[String] = ["NVDA"]) -> Bool {
            do { try OwnerFilingCheckValidator.validate(decode(json),symbols:symbols,companies:registry,now:clock); return true } catch { return false }
        }
        let valid = try object(["NVDA"])
        check(accepts(valid),"Valid initial bounded metadata receipt")
        for field in ["schema","scope","results","next_baseline","permissions","warnings"] {
            var json = valid; json.removeValue(forKey:field); check(!accepts(json),"Missing top-level field refused")
        }
        for field in ["extra","hash","research"] { var json = valid; json[field] = "invented"; check(!accepts(json),"Unknown top-level field refused") }
        func changed(_ mutate:(inout [String:Any])->Void) throws {
            var json = valid; mutate(&json); check(!accepts(json),"Malformed or conflicting receipt refused")
        }
        try changed { $0["warnings"] = [] }
        try changed { var p = $0["permissions"] as! [String:Any];p["model_use"] = true;$0["permissions"] = p }
        try changed { var p = $0["permissions"] as! [String:Any];p["expires_at"] = NSNull();$0["permissions"] = p }
        func issuerChange(_ mutate:(inout [String:Any])->Void) throws {
            try changed { json in var rows = json["results"] as! [[String:Any]];mutate(&rows[0]);json["results"] = rows }
        }
        for key in ["attempt_completed_at","metadata_retrieved_at","has_more","error_code"] { try issuerChange { $0.removeValue(forKey:key) } }
        try issuerChange { $0["unknown"] = true }
        try issuerChange { $0["company_cik"] = "0000320193" }
        try issuerChange { $0["symbols"] = ["GOOG"] }
        try issuerChange { $0["status"] = "no_new_within_window" }
        try issuerChange { $0["status"] = "new_to_baseline" }
        try issuerChange { $0["attempt_started_at"] = "2026-02-30T23:00:00Z" }
        try issuerChange { $0["attempt_completed_at"] = "2026-11-19T22:59:59Z" }
        try issuerChange { $0["metadata_retrieved_at"] = "2027-01-01T00:00:00Z" }
        try issuerChange { $0["cached_retrieved_at"] = retrieved }
        try issuerChange { $0["source_checked_at"] = NSNull() }
        try issuerChange { $0["has_more"] = true }
        try issuerChange { $0["has_more"] = 1 }
        try issuerChange { $0["current_filing_ids"] = [] }
        func descriptorChange(_ mutate:(inout [String:Any])->Void) throws {
            try issuerChange { row in var items = row["items"] as! [[String:Any]];mutate(&items[0]);row["items"] = items }
        }
        try descriptorChange { $0["form"] = "UNSUPPORTED" }
        try descriptorChange { $0["source_body"] = "not metadata" }
        try descriptorChange { $0["published_at"] = "2026-11-20" }
        try descriptorChange { $0["primary_url"] = "https://www.sec.gov/Archives/edgar/data/320193/000000000026000001/fictional.htm" }
        try descriptorChange { $0["primary_url"] = "https://www.sec.gov/Archives/edgar/data/1045810/000000000026000002/fictional.htm" }
        try changed { $0["next_baseline"] = ["schema":"sec-disclosure-baseline-v1","issuers":[:]] }
        for origin in ["cached_snapshot","unknown"] { check(accepts(try object(["NVDA"],origin:origin)),"Proved cache or explicit unknown origin accepted without invented source contact") }
        check(accepts(try object(["NVDA"],failed:["0001045810"])),"Failed issuer has no data or success baseline")
        var deadlineFailure = try object(["NVDA"],failed:["0001045810"])
        var deadlineRows = deadlineFailure["results"] as! [[String:Any]]
        deadlineRows[0]["error_code"] = "check_deadline_exceeded";deadlineFailure["results"] = deadlineRows
        check(accepts(deadlineFailure),"Aggregate-deadline failure remains an honest empty failed issuer")
        var hundred = try object(["NVDA"],ids:["0001045810":Array(1...100)])
        var rows = hundred["results"] as! [[String:Any]];rows[0]["has_more"] = true;hundred["results"] = rows
        check(accepts(hundred),"One hundred truncated supported descriptors accepted")
        check(!accepts(try object(["NVDA"],ids:["0001045810":Array(1...101)])),"More than one hundred descriptors refused")
        check(accepts(try object(["GOOG","GOOGL"]),symbols:["GOOG","GOOGL"]),"Aliases deduplicated by CIK while preserving requested order")
        for symbols in [[],["NVDA","NVDA"],["NOPE"],["NVDA","ANT","AAPL","TSM","GOOG","MSFT"]] {
            check((try? OwnerFilingCheckValidator.groups(symbols:symbols,companies:registry)) == nil,"Invalid symbol plan refused")
        }

        // Readiness can change without changing the session, registry or published results.
        let readiness = OwnerFilingCheckStore(now:{clock}), readinessSession = UUID()
        var readinessReads = 0, notices = 0
        var snapshotsAtNotice:[Bool] = []
        readiness.adopt(sessionID:readinessSession,companies:registry,checker:nil)
        let observation = readiness.objectWillChange.sink {
            notices += 1
            snapshotsAtNotice.append(readiness.snapshot(for:readinessSession) != nil)
        }
        let available:OwnerFilingCheckStore.Checker = { symbols in readinessReads += 1;return try decode(object(symbols)) }
        readiness.adopt(sessionID:readinessSession,companies:registry,checker:available)
        check(notices == 1 && snapshotsAtNotice == [false] && readiness.snapshot(for:readinessSession) != nil,
              "Same-session nil-to-enabled checker publishes before availability changes")
        let afterEnable = notices
        for _ in 0..<5 { _ = readiness.snapshot(for:readinessSession) }
        readiness.adopt(sessionID:readinessSession,companies:registry,checker:available)
        check(notices == afterEnable && readinessReads == 0,"Snapshot reads and unchanged readiness neither publish nor request metadata")
        readiness.adopt(sessionID:readinessSession,companies:registry,checker:nil)
        check(notices > afterEnable && readiness.snapshot(for:readinessSession) == nil && readinessReads == 0,
              "Disabling availability publishes and hides the snapshot without a read")
        let replacementSession = UUID(), beforeSession = notices
        readiness.adopt(sessionID:replacementSession,companies:registry,checker:available)
        check(notices > beforeSession && readiness.snapshot(for:readinessSession) == nil && readiness.snapshot(for:replacementSession) != nil && readinessReads == 0,
              "Changed session publishes and exposes readiness only for its own UUID")
        observation.cancel()

        let controlled = ControlledChecks(), store = OwnerFilingCheckStore(now:{clock}), session = UUID()
        store.adopt(sessionID:session,companies:registry,checker:controlled.read)
        check(controlled.calls.isEmpty && store.phase == .idle,"Init/adopt/render setup performs no read")
        check(store.snapshot(for:session) != nil && store.snapshot(for:UUID()) == nil,"Presentation verifies the owner's current session at read before an adopt callback")
        func run(_ symbols:[String],_ json:[String:Any]) async throws {
            let index = controlled.calls.count;store.check(symbols:symbols)
            try await waitFor { controlled.calls.count == index + 1 }
            controlled.calls[index].1.resume(returning:try decode(json))
            try await waitFor { store.phase != .checking }
        }
        try await run(["GOOG","GOOGL"],object(["GOOG","GOOGL"]))
        check(store.observations.count == 1 && store.observations[0].state == .firstSnapshot,"First issuer snapshot is not today's new filings")
        try await run(["GOOG"],object(["GOOG"],origin:"cached_snapshot"))
        check(store.observations[0].state == .noNewWithinCheckedWindow && store.observations[0].items.isEmpty,"Alias switch shares successful issuer baseline")
        check(store.observations[0].receipt.sourceCheckedAt == nil && store.observations[0].receipt.cachedRetrievedAt == retrieved,"Cache reread never advances source-check clock")
        try await run(["GOOG"],object(["GOOG"],ids:["0001652044":[1,2]]))
        check(store.observations[0].state == .newToLastCheck && store.observations[0].items.count == 1 && store.observations[0].items[0].publishedAt == "2026-01-02","New to baseline can be backdated; no today/new-news claim")
        try await run(["NVDA","GOOG"],object(["NVDA","GOOG"],failed:["0001652044"]))
        check(store.observations[0].state == .firstSnapshot && store.observations[1].state == .failed && store.observations[1].previousSuccessful?.currentFilingIds.count == 2,"Partial failure retains that issuer's previous successful window")
        try await run(["GOOG"],object(["GOOG"],ids:["0001652044":[2,1]]))
        check(store.observations[0].state == .noNewWithinCheckedWindow,"Failed issuer baseline and ordering independence preserved")
        try await run(["AAPL"],object(["AAPL"],ids:["0000320193":[]]))
        check(store.observations[0].state == .firstSnapshot,"Empty first window still distinguishes absent baseline")
        try await run(["AAPL"],object(["AAPL"],ids:["0000320193":[]]))
        check(store.observations[0].state == .noNewWithinCheckedWindow,"Previously empty successful baseline can be quiet")
        var invalidPartial = try object(["AAPL","NVDA"])
        var invalidRows = invalidPartial["results"] as! [[String:Any]]
        invalidRows[1]["company_cik"] = "0000320193";invalidPartial["results"] = invalidRows
        let beforeInvalid = store.latestReceipt
        try await run(["AAPL","NVDA"],invalidPartial)
        check(store.latestReceipt == beforeInvalid,"Malformed later issuer cannot partially commit earlier issuer state")
        try await run(["AAPL"],object(["AAPL"]))
        check(store.observations[0].state == .newToLastCheck,"Rejected receipt cannot advance a successful baseline")
        let beforeCancel = store.latestReceipt, cancelIndex = controlled.calls.count
        store.check(symbols:["NVDA"]);try await waitFor { controlled.calls.count == cancelIndex + 1 }
        store.cancel();controlled.calls[cancelIndex].1.resume(returning:try decode(object(["NVDA"])))
        try await Task.sleep(for:.milliseconds(15))
        check(store.latestReceipt == beforeCancel && store.phase == .complete,"Explicit cancellation rejects a noncooperative late result")
        let prior = store.latestReceipt, priorObservations = store.observations
        let badIndex = controlled.calls.count;store.check(symbols:["AAPL"])
        try await waitFor { controlled.calls.count == badIndex + 1 }
        controlled.calls[badIndex].1.resume(throwing:OwnerResearchError.offline)
        try await waitFor { store.phase != .checking }
        check(store.latestReceipt == prior && store.observations == priorObservations,"Whole request failure invents no receipt and retains previous successful state")
        let oldIndex = controlled.calls.count;store.check(symbols:["NVDA"])
        try await waitFor { controlled.calls.count == oldIndex + 1 }
        store.check(symbols:["AAPL"]);try await waitFor { controlled.calls.count == oldIndex + 2 }
        controlled.calls[oldIndex+1].1.resume(returning:try decode(object(["AAPL"],ids:["0000320193":[]])))
        try await waitFor { store.phase == .complete }
        controlled.calls[oldIndex].1.resume(returning:try decode(object(["NVDA"])))
        try await Task.sleep(for:.milliseconds(15))
        check(store.observations[0].companyCik == "0000320193","Superseded late check cannot replace current result")
        let lateIndex = controlled.calls.count;store.check(symbols:["GOOG"])
        try await waitFor { controlled.calls.count == lateIndex + 1 }
        store.adopt(sessionID:UUID(),companies:registry,checker:controlled.read)
        controlled.calls[lateIndex].1.resume(returning:try decode(object(["GOOG"])))
        try await Task.sleep(for:.milliseconds(15))
        check(store.observations.isEmpty && store.latestReceipt == nil && store.phase == .idle,"New session clears results/baseline and rejects old continuation")
        try await run(["GOOG"],object(["GOOG"]))
        check(store.observations[0].state == .firstSnapshot,"New session has no inherited comparison baseline")
        store.adopt(sessionID:UUID(),companies:registry,checker:nil)
        check(store.observations.isEmpty && store.latestReceipt == nil && store.snapshot(for:session) == nil,"Disconnect clears memory-only state and presentation access")

        // Existing authenticated transport, one symbols-only GET; no baseline/token in URL.
        FilingHTTP.data = try JSONSerialization.data(withJSONObject:valid)
        let client = try OwnerResearchAPIClient(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"c",count:64),session:OwnerResearchTransport.makeSession(protocolClasses:[FilingHTTP.self]))
        _ = try await client.filingCheck(symbols:["NVDA"],companies:registry)
        let request = FilingHTTP.captured.last!
        let components = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)!
        check(request.httpMethod == "GET" && request.url!.path == "/owner/v1/filings" && components.queryItems == [.init(name:"symbols",value:"NVDA")],"Explicit owner GET carries only requested symbols")
        check(request.value(forHTTPHeaderField:"Authorization") == "Bearer " + String(repeating:"c",count:64),"Existing bearer transport reused")
        let before = FilingHTTP.captured.count
        do { _ = try await client.filingCheck(symbols:["NOPE"],companies:registry);preconditionFailure("Unknown symbol sent") } catch {}
        check(FilingHTTP.captured.count == before,"Invalid client plan refused before transport")

        // Session-bound bridge captures the existing authenticated capability, not foreground slots.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("owner-filings-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let bridge = ControlledChecks()
        var foreground: CheckedContinuation<OwnerDraft,Error>?
        let owner = OwnerResearchStore(files:ResearchFileStore(directory:directory),now:{clock},factory:{_,_ in
            OwnerResearchLoaders(companies:{registry},drafts:{_ in throw OwnerResearchError.invalidResponse},draft:{_,_ in
                try await withCheckedThrowingContinuation { foreground = $0 }
            },filings:{symbols,_ in try await bridge.read(symbols)})
        })
        check(bridge.calls.isEmpty && owner.filingChecks.phase == .idle && owner.filingChecks.latestReceipt == nil,"Owner initializes its filing-check instance without a metadata read")
        try owner.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"c",count:64))
        try await waitFor { owner.isConnected }
        check(bridge.calls.isEmpty && owner.filingChecks.snapshot(for:owner.sessionID) == nil,"Connect does not check filings or enable a checker implicitly")
        let foregroundID = "research:" + String(repeating:"a",count:64)
        owner.loadDraft(symbol:"NVDA",versionID:foregroundID)
        try await waitFor { foreground != nil }
        let reading = Task { try await owner.checkFilings(symbols:["NVDA"]) }
        try await waitFor { bridge.calls.count == 1 }
        check(owner.requestedDraftID == foregroundID && owner.requestedDraftSymbol == "NVDA" && owner.detailPhase == .loading && owner.listings.isEmpty,"Filing bridge leaves an active foreground request and lists untouched")
        bridge.calls[0].1.resume(returning:try decode(valid))
        let success = try await reading.value
        check(success == (try decode(valid)) && owner.requestedDraftID == foregroundID && owner.detailPhase == .loading,"Valid filing receipt returns without completing or cancelling foreground detail")
        foreground!.resume(throwing:OwnerResearchError.offline)
        try await waitFor { if case .failed = owner.detailPhase { return true };return false }
        let stale = Task { try await owner.checkFilings(symbols:["NVDA"]) }
        try await waitFor { bridge.calls.count == 2 }
        owner.disconnect();bridge.calls[1].1.resume(returning:try decode(valid))
        do { _ = try await stale.value;preconditionFailure("Old session accepted") } catch is CancellationError { checks += 1 }
        try owner.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"c",count:64))
        try await waitFor { owner.isConnected }
        let cancelled = Task { try await owner.checkFilings(symbols:["NVDA"]) }
        try await waitFor { bridge.calls.count == 3 }
        cancelled.cancel();bridge.calls[2].1.resume(throwing:OwnerResearchError.offline)
        do { _ = try await cancelled.value;preconditionFailure("Cancellation changed to transport failure") } catch is CancellationError { checks += 1 }
        let invalidCount = bridge.calls.count
        do { _ = try await owner.checkFilings(symbols:["NOPE"]);preconditionFailure("Unknown registry symbol reached bridge") } catch {}
        check(bridge.calls.count == invalidCount,"Bridge selection validates before source-capable closure")

        // Re-presenting the workspace reuses the owner's immutable memory-only instance.
        let firstUI = owner.filingChecks
        func adoptForUI(_ checks:OwnerFilingCheckStore) {
            checks.adopt(sessionID:owner.sessionID,companies:owner.companies,checker:{ [weak owner] symbols in
                guard let owner else { throw CancellationError() }
                return try await owner.checkFilings(symbols:symbols)
            })
        }
        adoptForUI(firstUI)
        check(bridge.calls.count == invalidCount,"Presentation adoption performs no read")
        firstUI.check(symbols:["NVDA"])
        try await waitFor { bridge.calls.count == invalidCount + 1 }
        bridge.calls[invalidCount].1.resume(returning:try decode(valid))
        try await waitFor { firstUI.phase == .complete }
        check(firstUI.observations[0].state == .firstSnapshot,"First explicit owner-owned check establishes its initial snapshot")
        let secondUI = owner.filingChecks
        adoptForUI(secondUI)
        check(firstUI === secondUI && secondUI.latestReceipt == firstUI.latestReceipt && bridge.calls.count == invalidCount + 1,
              "A reopened UI reference shares the same instance and receipt without reading")
        secondUI.check(symbols:["NVDA"])
        try await waitFor { bridge.calls.count == invalidCount + 2 }
        bridge.calls[invalidCount+1].1.resume(returning:try decode(valid))
        try await waitFor { secondUI.phase == .complete }
        check(secondUI.observations[0].state == .noNewWithinCheckedWindow,"Reopened workspace compares against the same successful in-memory baseline")
        secondUI.check(symbols:["GOOG"])
        try await waitFor { bridge.calls.count == invalidCount + 3 }
        owner.disconnect()
        check(owner.filingChecks === firstUI && firstUI.phase == .idle && firstUI.observations.isEmpty && firstUI.latestReceipt == nil && firstUI.snapshot(for:owner.sessionID) == nil,
              "Owner disconnect cancels and clears the owned instance synchronously without view callbacks")
        bridge.calls[invalidCount+2].1.resume(returning:try decode(object(["GOOG"])))
        try await Task.sleep(for:.milliseconds(15))
        check(firstUI.phase == .idle && firstUI.observations.isEmpty && firstUI.latestReceipt == nil,"Pending late filing response cannot restore state after owner disconnect")
        let afterDisconnectCount = bridge.calls.count
        try owner.connect(address:"http://127.0.0.1:8788",sessionToken:String(repeating:"c",count:64))
        try await waitFor { owner.isConnected }
        check(bridge.calls.count == afterDisconnectCount && owner.filingChecks === firstUI && firstUI.snapshot(for:owner.sessionID) == nil,
              "Reconnect preserves instance identity but neither baseline access nor automatic source reads")
        adoptForUI(firstUI)
        firstUI.check(symbols:["NVDA"])
        try await waitFor { bridge.calls.count == afterDisconnectCount + 1 }
        bridge.calls[afterDisconnectCount].1.resume(returning:try decode(valid))
        try await waitFor { firstUI.phase == .complete }
        check(firstUI.observations[0].state == .firstSnapshot,"New owner session starts with no prior comparison baseline")
        owner.disconnect()
        print("PASS: \(checks) explicit filing-check Codable/metadata/baseline/session/transport checks; authored data, no network or model.")
    }
}
