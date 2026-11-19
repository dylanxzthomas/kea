import Foundation

/// Read-only local DTO benchmark; no transport, credentials or app-container IO.
@main struct OwnerValidationCacheBenchmark {
    static func main() throws {
        let clock = ContinuousClock()
        func milliseconds(_ duration: Duration) -> Double {
            let parts = duration.components
            return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
        }
        func measure(_ body: () throws -> Void) rethrows -> Double {
            let start = clock.now; try body(); return milliseconds(start.duration(to: clock.now))
        }
        func stats(_ samples: [Double]) -> [String: Double] {
            let ordered = samples.sorted()
            return ["median_ms": ordered[ordered.count / 2], "p95_ms": ordered[Int(Double(ordered.count - 1) * 0.95)], "max_ms": ordered.last!]
        }
        for path in CommandLine.arguments.dropFirst() {
            let draft = try ResearchJSON.decoder.decode(OwnerDraft.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
            let now = ISO8601DateFormatter().date(from: draft.inspectedAt)!
            var cache = OwnerDraftValidationCache()
            let cold = measure { precondition(cache.permits(draft, now: now)) }
            var cached: [Double] = [], uncached: [Double] = []
            for _ in 0..<100 {
                cached.append(measure { precondition(cache.permits(draft, now: now)) })
                uncached.append(try measure { try OwnerResearchValidator.validate(draft, now: now) })
            }
            let result: [String: Any] = ["file": URL(fileURLWithPath: path).lastPathComponent, "iterations": 100, "cold_cache_ms": cold,
                "cached_including_full_key_encoding": stats(cached), "full_validator": stats(uncached), "retained_key_bytes": cache.retainedKeyBytes]
            print(String(data: try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys]), encoding: .utf8)!)
        }
    }
}
