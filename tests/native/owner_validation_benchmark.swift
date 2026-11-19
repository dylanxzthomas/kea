import Foundation

// Read exactly the explicitly supplied safe owner DTO. No app container,
// credential, server, source or model is accessed. File I/O/decoding are untimed.
@main struct OwnerValidationBenchmark {
    @inline(never) static func validate(_ draft:OwnerDraft) throws {
        try OwnerResearchValidator.validate(draft,now:Date())
    }

    @inline(never) static func exactKey(_ draft:OwnerDraft) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(draft)
    }

    static func main() throws {
        let input = URL(fileURLWithPath:CommandLine.arguments[1])
        let count = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2])! : 100
        precondition((1...1000).contains(count))
        let draft = try ResearchJSON.decoder.decode(OwnerDraft.self,from:Data(contentsOf:input))
        func measured() throws -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            try autoreleasepool {try validate(draft)}
            return Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000
        }
        let first = try measured()
        for _ in 0..<4 {_ = try measured()}
        var samples:[Double] = []
        for _ in 0..<count {samples.append(try measured())}
        var keySamples:[Double] = []
        var hashSink = 0
        var keyBytes = 0
        for _ in 0..<count {
            let start = DispatchTime.now().uptimeNanoseconds
            try autoreleasepool {
                let key = try exactKey(draft)
                keyBytes = key.count
                hashSink ^= key.hashValue
            }
            keySamples.append(Double(DispatchTime.now().uptimeNanoseconds-start)/1_000_000)
        }
        let output:[String:Any] = [
            "input":input.lastPathComponent,"main_thread":Thread.isMainThread,
            "first_ms":first,"repeat_ms":samples,"source_count":draft.sources.count,
            "exact_key_encode_and_hash_ms":keySamples,"exact_key_bytes":keyBytes,"hash_sink":hashSink,
            "source_characters":draft.sources.map(\.excerpt.unicodeScalars.count).reduce(0,+),
            "facts":draft.draft.facts.count,"interpretations":draft.draft.interpretations.count,
            "comparisons":draft.comparisons.count,"policy":draft.provenance.policyVersion,
        ]
        let data = try JSONSerialization.data(withJSONObject:output,options:[.sortedKeys])
        print(String(decoding:data,as:UTF8.self))
    }
}
