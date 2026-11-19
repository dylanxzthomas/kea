import Foundation

@main struct OwnerValidationCacheCheck {
    @MainActor static func main() throws {
        let input = URL(fileURLWithPath: CommandLine.arguments[1])
        let original = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: input.appendingPathComponent("draft.json")))
        func object(_ draft: OwnerDraft) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(draft)) as! [String: Any]
        }
        func changed(_ draft: OwnerDraft, _ edit: (inout [String: Any]) -> Void) throws -> OwnerDraft {
            var value = try object(draft); edit(&value)
            return try JSONDecoder().decode(OwnerDraft.self, from: JSONSerialization.data(withJSONObject: value))
        }
        let clock = ISO8601DateFormatter().date(from: original.inspectedAt)!.addingTimeInterval(1)
        var checks = 0, validations = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        var cache = OwnerDraftValidationCache(validate: { draft, now in
            validations += 1; try OwnerResearchValidator.validate(draft, now: now)
        })
        check(cache.permits(original, now: clock), "First complete validation passes")
        for _ in 0..<20 { check(cache.permits(original, now: clock), "Warm full-value proof remains eligible") }
        check(validations == 1 && cache.entryCount == 1, "Warm reads reuse exactly one positive structural proof")
        let altered = try changed(original) { value in
            var draft = value["draft"] as! [String: Any]; draft["title"] = "Different valid title"; value["draft"] = draft
        }
        check(cache.permits(altered, now: clock) && validations == 2, "Same version ID with changed valid content must be fully revalidated")
        let invalid = try changed(original) { value in
            var sources = value["sources"] as! [[String: Any]]; sources[0]["excerpt"] = "Unrelated body"; value["sources"] = sources
        }
        check(!cache.permits(invalid, now: clock) && !cache.permits(invalid, now: clock) && validations == 4 && cache.entryCount == 2,
              "Same-ID changed invalid body never reuses or creates a positive proof")

        // Swift String equality intentionally equates these two quote spellings.
        // Literal source binding does not: the full serialized Data key must differ.
        let nfc = "Caf\u{00e9} results improved."
        let nfd = "Cafe\u{0301} results improved."
        let unicode = try changed(original) { value in
            value["comparisons"] = []
            var sources = value["sources"] as! [[String: Any]]; sources[0]["excerpt"] = nfc; value["sources"] = sources
            let citation: [String: Any] = ["evidenceId": sources[0]["id"]!, "sourceVersion": sources[0]["sourceVersion"]!, "quote": nfc]
            var draft = value["draft"] as! [String: Any]
            draft["summary"] = nfc; draft["facts"] = [["text": nfc, "citations": [citation], "qualifier": ""]]; draft["interpretations"] = []
            value["draft"] = draft
        }
        let mismatched = try changed(unicode) { value in
            var draft = value["draft"] as! [String: Any], facts = draft["facts"] as! [[String: Any]]
            var citations = facts[0]["citations"] as! [[String: Any]]; citations[0]["quote"] = nfd
            facts[0]["citations"] = citations; draft["facts"] = facts; value["draft"] = draft
        }
        check(unicode == mismatched, "Regression exercises canonical Swift equality collision")
        check(cache.permits(unicode, now: clock), "NFC source and exact NFC quote accepted")
        let beforeUnicode = validations
        check(!cache.permits(mismatched, now: clock) && validations == beforeUnicode + 1,
              "NFD-only citation alteration misses byte-key cache and fails exact source binding")
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        check(try encoder.encode(unicode) != encoder.encode(mismatched), "Sorted JSON Data preserves distinct citation bytes")

        // The complete proof is immutable, but current clock eligibility is not.
        let day = ISO8601DateFormatter().date(from: "2030-01-01T00:00:00Z")!
        let timed = try changed(original) { value in
            value["inspectedAt"] = "2030-01-01T00:00:00.2500000Z"
            var sources = value["sources"] as! [[String: Any]], permissions = sources[0]["permissions"] as! [String: Any]
            permissions["expiresAt"] = "2030-01-01T01:00:00.5000000+01:00"
            sources[0]["permissions"] = permissions; value["sources"] = sources
        }
        let beforeTimed = validations
        check(cache.permits(timed, now: day.addingTimeInterval(0.25)), "Inspection instant is eligible")
        check(!cache.permits(timed, now: day.addingTimeInterval(0.249)), "Warm proof cannot bypass clock rollback before inspection")
        check(cache.permits(timed, now: day.addingTimeInterval(0.499)), "Warm proof remains available strictly before fractional expiry")
        check(!cache.permits(timed, now: day.addingTimeInterval(0.5)), "Exact timezone-normalized expiry boundary withdraws content")
        check(!cache.permits(timed, now: day.addingTimeInterval(0.501)) && validations == beforeTimed + 1,
              "Expired warm entry does not trigger repeated immutable validation")
        for now in [0.249, 0.25, 0.499, 0.5, 0.501] {
            let date = day.addingTimeInterval(now)
            let direct = (try? OwnerResearchValidator.validate(timed, now: date)) != nil
            check(cache.permits(timed, now: date) == direct, "Cached eligibility matches full validator at clock boundaries")
        }
        let precise = try changed(timed) { value in
            value["inspectedAt"] = "2030-01-01T00:00:00.2501234Z"
            var sources = value["sources"] as! [[String: Any]], permissions = sources[0]["permissions"] as! [String: Any]
            permissions["expiresAt"] = "2030-01-01T01:00:00.5005678+01:00"
            sources[0]["permissions"] = permissions; value["sources"] = sources
        }
        for offset in [0.25005, 0.2502, 0.5002, 0.5009] {
            let date = day.addingTimeInterval(offset)
            let direct = (try? OwnerResearchValidator.validate(precise, now: date)) != nil
            check(cache.permits(precise, now: date) == direct, "Sub-millisecond inspection/expiry exactly matches public validator arithmetic")
        }
        let malformed = try changed(timed) { value in value["inspectedAt"] = "2030-02-30T00:00:00Z" }
        check(!cache.permits(malformed, now: day.addingTimeInterval(9_000_000)), "Malformed calendar date cannot create a proof")

        cache.removeAll()
        var versions: [OwnerDraft] = []
        for index in 0..<33 {
            versions.append(try changed(original) { value in
                var draft = value["draft"] as! [String: Any]; draft["title"] = "Valid variation \(index)"; value["draft"] = draft
            })
        }
        for draft in versions.prefix(32) { check(cache.permits(draft, now: clock), "Bounded count fixture validates") }
        let beforeHit = validations
        check(cache.permits(versions[0], now: clock) && validations == beforeHit, "Touch refreshes recency without revalidation")
        check(cache.permits(versions[32], now: clock) && cache.entryCount == 32, "Entry 33 evicts least recently used proof")
        let afterInsert = validations
        check(cache.permits(versions[0], now: clock) && validations == afterInsert, "Recently used proof survives count eviction")
        check(cache.permits(versions[1], now: clock) && validations == afterInsert + 1, "Evicted full value is validated again")

        // Native limits count Unicode scalars, while the cache bounds actual key
        // bytes. Large but valid Unicode excerpts force byte eviction below 32.
        cache.removeAll()
        let wide = try changed(unicode) { value in
            let firstSource = (value["sources"] as! [[String: Any]])[0]
            value["sources"] = (0..<20).map { index -> [String: Any] in
                var source = firstSource
                if index > 0 { source["id"] = "wide:\(index)" }
                source["excerpt"] = nfc + String(repeating: "界", count: 11_900)
                return source
            }
        }
        let width = try encoder.encode(wide).count
        check(width > 600_000 && width < 2_000_000, "Wide fixture exercises real retained-byte limit")
        for index in 0..<5 {
            let item = try changed(wide) { value in
                var draft = value["draft"] as! [String: Any]; draft["title"] = "Wide variation \(index)"; value["draft"] = draft
            }
            check(cache.permits(item, now: clock), "Large valid record remains usable under byte pressure")
            check(cache.retainedKeyBytes <= 2_000_000 && cache.entryCount <= 32, "Retained keys remain within both hard bounds")
        }
        check(cache.entryCount < 5, "Byte pressure evicts before count limit")
        let oversized = try changed(wide) { value in
            let source = (value["sources"] as! [[String: Any]])[0]
            let small: [String: Any] = ["evidenceId": source["id"]!, "sourceVersion": source["sourceVersion"]!, "quote": nfc]
            let long: [String: Any] = ["evidenceId": source["id"]!, "sourceVersion": source["sourceVersion"]!, "quote": source["excerpt"]!]
            var draft = value["draft"] as! [String: Any]
            let fact: [String: Any] = ["text": nfc, "qualifier": "", "citations": [small] + Array(repeating: long, count: 7)]
            let interpretation: [String: Any] = ["text": "Demand could change.", "qualifier": "Possible interpretation, not a forecast.", "citations": Array(repeating: long, count: 8)]
            draft["facts"] = Array(repeating: fact, count: 3)
            draft["interpretations"] = Array(repeating: interpretation, count: 2)
            value["draft"] = draft
        }
        check(try encoder.encode(oversized).count > 2_000_000, "Oversized fixture exceeds retained-byte budget")
        let beforeOversized = validations, countBeforeOversized = cache.entryCount, bytesBeforeOversized = cache.retainedKeyBytes
        check(cache.permits(oversized, now: clock) && cache.permits(oversized, now: clock), "Uncacheable valid full value still uses complete validation")
        check(validations == beforeOversized + 2 && cache.entryCount == countBeforeOversized && cache.retainedKeyBytes == bytesBeforeOversized,
              "Oversized keys are never retained or allowed to evict bounded proofs")
        cache.removeAll()
        check(cache.entryCount == 0 && cache.retainedKeyBytes == 0, "Explicit clearing releases cached proofs and key accounting")

        // Store integration returns the candidate itself, never cached old text.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("owner-cache-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var storeClock = clock
        let owner = OwnerResearchStore(files: ResearchFileStore(directory: root), now: {storeClock})
        check(owner.availableDraft(original) == original && owner.availableDraft(altered)?.draft.title == "Different valid title", "Store hot path returns exact candidate, including same-ID changed body")
        check(owner.availableDraft(invalid) == nil && owner.availableDraft(nil) == nil, "Store rejects invalid or missing candidate")
        storeClock = day.addingTimeInterval(0.25)
        check(owner.availableDraft(timed) != nil, "Store caches eligible finite draft")
        storeClock = day.addingTimeInterval(0.5)
        check(owner.availableDraft(timed) == nil, "Store hot path withdraws warm proof at expiry")
        print("PASS: \(checks) exact-byte owner validation cache and Store eligibility checks; no network.")
    }
}
