import Foundation

// Offline: temporary files and an in-memory transport only. No network, keys or real users.
@main struct AnalyticsCheck {
    actor Recorder {
        var requests: [URLRequest] = []
        var statuses: [Int]
        init(statuses: [Int]) { self.statuses = statuses }
        func next(_ request: URLRequest) -> Int {
            requests.append(request)
            return statuses.isEmpty ? 200 : statuses.removeFirst()
        }
        var count: Int { requests.count }
        func body(_ index: Int) -> [String: Any]? {
            guard index < requests.count, let data = requests[index].httpBody else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
    }

    @MainActor static func main() async throws {
        var checks = 0
        func check(_ value: Bool, _ label: String) { precondition(value, label); checks += 1 }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("kea-analytics-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // Queue: order, cap, acknowledge by id, persistence.
        var queue = AnalyticsQueue(cap: 3)
        for i in 0..<5 { queue.append(.init(event: "e\(i)", distinctID: "d", properties: [:], timestamp: t0.addingTimeInterval(Double(i)))) }
        check(queue.events.map(\.event) == ["e2", "e3", "e4"], "cap drops oldest")
        check(queue.dropped == 2, "dropped count")
        let batch = queue.nextBatch(limit: 2)
        check(batch.map(\.event) == ["e2", "e3"], "batch oldest first")
        queue.append(.init(event: "e5", distinctID: "d", properties: [:], timestamp: t0))
        queue.acknowledge(batch)
        check(queue.events.map(\.event) == ["e4", "e5"], "acknowledge keeps events queued meanwhile")
        let file = root.appendingPathComponent("q.json")
        try queue.save(to: file)
        let reloaded = AnalyticsQueue.load(from: file, cap: 3)
        check(reloaded.events == queue.events, "queue survives relaunch")
        check(AnalyticsQueue.load(from: root.appendingPathComponent("missing.json")).isEmpty, "missing file is empty queue")

        // Backoff.
        var backoff = AnalyticsBackoff()
        check(backoff.delay == 0 && backoff.allowsAttempt(now: t0, lastFailure: nil), "no failures, no wait")
        backoff.fail(); check(backoff.delay == 30, "first retry 30s")
        backoff.fail(); check(backoff.delay == 60, "second retry 60s")
        for _ in 0..<10 { backoff.fail() }
        check(backoff.delay == 900, "capped at 15 minutes")
        check(!backoff.allowsAttempt(now: t0.addingTimeInterval(899), lastFailure: t0), "waits out the delay")
        check(backoff.allowsAttempt(now: t0.addingTimeInterval(900), lastFailure: t0), "retries after the delay")
        backoff.succeed(); check(backoff.delay == 0, "success resets")

        // Privacy filter.
        let cleaned = AnalyticsSanitizer.clean(["screen": "memo", "ticker": "NVDA", "email": "a@b.c", "query_text": "my note",
                                                 "portfolio_value": 1234.5, "price": 10, "access_token": "x", "button_name": "ask_kea",
                                                 "answer": .string(String(repeating: "a", count: 90)), "seconds": 3.2, "question_key": "goals"])
        check(cleaned["screen"] == "memo" && cleaned["ticker"] == "NVDA" && cleaned["seconds"] == 3.2, "keeps safe fields")
        check(cleaned["button_name"] == "ask_kea" && cleaned["question_key"] == "goals", "keeps allowed names")
        check(cleaned["email"] == nil && cleaned["query_text"] == nil && cleaned["portfolio_value"] == nil
              && cleaned["price"] == nil && cleaned["access_token"] == nil, "drops text, money and secrets")
        check(cleaned["answer"] == nil && cleaned["answer_length"] == .number(90), "long strings become a length")

        // Screen timer: pauses in the background, rounds to 0.1 s, resets per visit.
        var timer = ScreenTimer()
        timer.start(at: t0)
        timer.start(at: t0.addingTimeInterval(5))           // repeated start ignored
        timer.pause(at: t0.addingTimeInterval(12.34))
        timer.pause(at: t0.addingTimeInterval(20))          // repeated pause ignored
        timer.start(at: t0.addingTimeInterval(100))
        let seconds = timer.stop(at: t0.addingTimeInterval(103))
        check(seconds == 15.3, "visible time excludes background (got \(seconds))")
        check(timer.stop(at: t0.addingTimeInterval(200)) == 0, "stop resets")
        var backwards = ScreenTimer()
        backwards.start(at: t0)
        check(backwards.stop(at: t0.addingTimeInterval(-5)) == 0, "clock going back never counts negative time")

        // Batch body.
        let body = try PostHogBatch.body(apiKey: "phc_test", events: [.init(event: "screen_viewed", distinctID: "u1", properties: ["seconds": 2], timestamp: t0, uuid: "id-1")])
        let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let first = (json["batch"] as! [[String: Any]])[0]
        check(json["api_key"] as? String == "phc_test" && first["distinct_id"] as? String == "u1" && first["uuid"] as? String == "id-1", "batch shape")
        check((first["timestamp"] as? String)?.hasPrefix("2027-01-15") == true, "ISO timestamp kept from capture time")

        // Mirror policy.
        check(AnalyticsMirrorPolicy.mirrors("onboarding_step_completed") && AnalyticsMirrorPolicy.mirrors("signup_completed")
              && AnalyticsMirrorPolicy.mirrors("referral_link_opened") && AnalyticsMirrorPolicy.mirrors("feedback_submitted"), "funnel events mirrored")
        check(!AnalyticsMirrorPolicy.mirrors("screen_viewed") && !AnalyticsMirrorPolicy.mirrors("$screen"), "browsing not mirrored")

        // PostHog provider over a fake transport: success, server error keeps events, 4xx drops.
        let defaults = UserDefaults(suiteName: "kea-analytics-check-\(UUID().uuidString)")!
        KeaAnalyticsConsent.isEnabled = true
        let recorder = Recorder(statuses: [503, 200, 400])
        let provider = PostHogProvider(apiKey: "phc_test", host: URL(string: "https://example.invalid")!,
                                       transport: { request in (Data(), await recorder.next(request)) },
                                       storeURL: root.appendingPathComponent("ph.json"), defaults: defaults,
                                       batchSize: 2, startTimers: false)
        let anon = provider.distinctID
        check(!anon.isEmpty && provider.distinctID == anon, "anonymous id is stable")
        provider.track("onboarding_started", properties: ["variant": "default", "email": "x@y.z"])
        provider.screen("kea", properties: [:])
        provider.track("ask_kea", properties: [:])
        check(provider.pendingCount == 3, "three queued")
        var sent = await provider.send(now: t0)
        check(sent == 0 && provider.pendingCount == 3, "server error keeps everything")
        sent = await provider.send(now: t0.addingTimeInterval(10))
        let attempts = await recorder.count
        check(sent == 0 && attempts == 1, "backoff blocks an early retry")
        sent = await provider.send(now: t0.addingTimeInterval(31))
        check(sent == 2 && provider.pendingCount == 0, "retry sends a batch of two, then 4xx drops the rest (sent \(sent), left \(provider.pendingCount))")
        let firstSent = await recorder.body(1)
        let firstProps = ((firstSent?["batch"] as? [[String: Any]])?.first?["properties"]) as? [String: Any]
        check(firstProps?["email"] == nil && firstProps?["variant"] as? String == "default", "sent properties are sanitized")
        provider.identify(userID: "user-1", traits: ["experience": "few_years"])
        check(provider.distinctID == "user-1", "identify switches the id")
        provider.reset()
        check(provider.distinctID != "user-1" && provider.distinctID != anon, "reset starts a new anonymous id")
        KeaAnalyticsConsent.isEnabled = false
        provider.track("tap", properties: [:])
        check(provider.pendingCount == 1, "opted out: nothing new queued (only the identify remains)")
        _ = await provider.send(now: t0.addingTimeInterval(10_000))
        check(provider.pendingCount == 0, "opted out: the queue is cleared")
        KeaAnalyticsConsent.isEnabled = true

        // Flags.
        let decide = #"{"featureFlags":{"onboarding-questions-first":true,"welcome-copy":"variant-b","off":false}}"#.data(using: .utf8)!
        let flags = KeaAnalyticsFlags.parse(decide)
        check(flags["onboarding-questions-first"] == .bool(true) && flags["welcome-copy"] == .string("variant-b"), "decide flags parsed")
        let v2 = #"{"flags":{"welcome-copy":{"enabled":true,"variant":"b"},"x":{"enabled":false}}}"#.data(using: .utf8)!
        let parsed2 = KeaAnalyticsFlags.parse(v2)
        check(parsed2["welcome-copy"] == .string("b") && parsed2["x"] == .bool(false), "flags v2 parsed")

        // Mirror provider: waits for a token, then inserts funnel events only.
        let mirrorRecorder = Recorder(statuses: [201])
        let tokenBox = TokenBox()
        let mirror = SupabaseMirrorProvider(baseURL: URL(string: "https://example.invalid")!, anonKey: "anon",
                                            tokenProvider: { await tokenBox.token }, transport: { request in (Data(), await mirrorRecorder.next(request)) })
        mirror.track("screen_viewed", properties: [:])
        mirror.track("signup_completed", properties: ["method": "email"])
        check(mirror.pendingCount == 1, "only funnel events wait for the mirror")
        let withoutToken = await mirror.send()
        check(withoutToken == 0 && mirror.pendingCount == 1, "no token: kept")
        await tokenBox.set("jwt")
        // track() also flushes in the background, so either send may be the one that inserts.
        _ = await mirror.send()
        for _ in 0..<200 where mirror.pendingCount > 0 { try? await Task.sleep(for: .milliseconds(5)); _ = await mirror.send() }
        let inserts = await mirrorRecorder.count
        check(mirror.pendingCount == 0 && inserts == 1, "token: inserted exactly once")
        let insert = await mirrorRecorder.requests.first
        check(insert?.url?.path == "/rest/v1/events_mirror" && insert?.value(forHTTPHeaderField: "Authorization") == "Bearer jwt", "insert goes to events_mirror with the user's token")

        // Feedback outbox and client.
        let outbox = FeedbackOutbox(url: root.appendingPathComponent("fb.json"))
        let meta = FeedbackReport.Metadata(appVersion: "0.1.0", build: "99", device: "iPhone17,1", os: "iOS 27.0", screen: "memo")
        for i in 0..<12 { try outbox.add(FeedbackReport(kind: .bug, text: "r\(i)", metadata: meta)) }
        check(outbox.load().count == 10 && outbox.load().first?.text == "r2", "outbox keeps the latest ten")
        let report = FeedbackReport(kind: .idea, text: "make it faster", metadata: meta, screenshot: Data([0xFF, 0xD8]))
        let feedbackRecorder = Recorder(statuses: [200, 201])
        let client = FeedbackClient(baseURL: URL(string: "https://example.invalid")!, anonKey: "anon",
                                    transport: { request in (Data(), await feedbackRecorder.next(request)) })
        try await client.send(report, token: "jwt", userID: "user-1")
        let upload = await feedbackRecorder.requests[0]
        check(upload.url?.path == "/storage/v1/object/feedback-screenshots/user-1/\(report.id.uuidString.lowercased()).jpg", "screenshot under the user's folder")
        let row = await feedbackRecorder.body(1)
        check(row?["kind"] as? String == "idea" && row?["screenshot_path"] as? String != nil && row?["build"] as? String == "99", "feedback row carries metadata and screenshot path")
        let failing = FeedbackClient(baseURL: URL(string: "https://example.invalid")!, anonKey: "anon", transport: { _ in (Data(), 500) })
        var threw = false
        do { try await failing.send(FeedbackReport(kind: .bug, text: "x", metadata: meta), token: "jwt", userID: "u") } catch { threw = true }
        check(threw, "a rejected insert is reported so the report stays in the outbox")

        print("PASS: \(checks) analytics queue, backoff, privacy, screen-time, PostHog, mirror and feedback checks; no network.")
    }

    actor TokenBox {
        var token: String?
        func set(_ value: String) { token = value }
    }
}
