//
//  FeedbackModels.swift
//  Kea
//
//  Feedback reports: the model (`FeedbackReport`), the on-device outbox that holds up to 10 unsent
//  reports (Application Support/Feedback/outbox.json), and `FeedbackClient`, which uploads the
//  screenshot to the Supabase `feedback-screenshots` bucket and inserts a `feedback` row.
//  Design: docs/design/accounts-analytics-growth.md
//

import Foundation

/// A bug report or idea, with the context needed to act on it.
struct FeedbackReport: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case bug, idea, other
        var title: String {
            switch self {
            case .bug: "Something's broken"
            case .idea: "An idea"
            case .other: "Something else"
            }
        }
        var symbol: String {
            switch self {
            case .bug: "ladybug"
            case .idea: "lightbulb"
            case .other: "bubble.left"
            }
        }
    }

    /// App version, build, device model, OS and the screen the report was opened from.
    struct Metadata: Codable, Equatable, Sendable {
        let appVersion: String
        let build: String
        let device: String
        let os: String
        let screen: String
    }

    var id = UUID()
    var kind: Kind
    var text: String
    var metadata: Metadata
    var createdAt = Date()
    /// JPEG of the screen the report came from, kept with the report until it is sent.
    var screenshot: Data?

    var isSendable: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || screenshot != nil }
}

/// Reports wait here when the user is signed out or offline, and go out with the next send.
struct FeedbackOutbox {
    let url: URL

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Feedback/outbox.json")
    }

    func load() -> [FeedbackReport] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? AnalyticsQueue.decoder.decode([FeedbackReport].self, from: data)) ?? []
    }

    func save(_ reports: [FeedbackReport]) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Ten reports at most: a stuck outbox shouldn't grow without bound.
        try AnalyticsQueue.encoder.encode(Array(reports.suffix(10))).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func add(_ report: FeedbackReport) throws { try save(load() + [report]) }
    func remove(_ id: UUID) throws { try save(load().filter { $0.id != id }) }
}

/// Sends a report to Supabase: the screenshot to the private `feedback-screenshots` bucket under the
/// user's id, then a `feedback` row that points at it.
struct FeedbackClient: Sendable {
    let baseURL: URL
    let anonKey: String
    let transport: AnalyticsTransport

    enum SendError: Error, Equatable { case signedOut, rejected(Int) }

    /// Uploads the screenshot (if any) and inserts the row with the user's token. A failed screenshot
    /// upload doesn't stop the row; a 409 (row already exists) counts as sent.
    func send(_ report: FeedbackReport, token: String, userID: String) async throws {
        var screenshotPath: String?
        if let image = report.screenshot {
            let path = "\(userID)/\(report.id.uuidString.lowercased()).jpg"
            var upload = URLRequest(url: baseURL.appendingPathComponent("storage/v1/object/feedback-screenshots/\(path)"))
            upload.httpMethod = "POST"
            upload.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
            upload.setValue(anonKey, forHTTPHeaderField: "apikey")
            upload.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            // No x-upsert: each path is unique, and screenshots stay insert-only (no read or update policy).
            upload.httpBody = image
            upload.timeoutInterval = 30
            let (_, status) = try await transport(upload)
            if (200..<300).contains(status) { screenshotPath = path }
            // A failed screenshot doesn't block the report itself.
        }
        struct Row: Encodable {
            let id: String
            let kind: String
            let body: String
            let screen: String
            let app_version: String
            let build: String
            let device: String
            let os_version: String
            let screenshot_path: String?
            let created_at: Date
        }
        let row = Row(id: report.id.uuidString.lowercased(), kind: report.kind.rawValue, body: report.text, screen: report.metadata.screen,
                      app_version: report.metadata.appVersion, build: report.metadata.build, device: report.metadata.device,
                      os_version: report.metadata.os, screenshot_path: screenshotPath, created_at: report.createdAt)
        var insert = URLRequest(url: baseURL.appendingPathComponent("rest/v1/feedback"))
        insert.httpMethod = "POST"
        insert.setValue("application/json", forHTTPHeaderField: "Content-Type")
        insert.setValue(anonKey, forHTTPHeaderField: "apikey")
        insert.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        insert.setValue("return=minimal,resolution=ignore-duplicates", forHTTPHeaderField: "Prefer")
        insert.httpBody = try AnalyticsQueue.encoder.encode(row)
        insert.timeoutInterval = 20
        let (_, status) = try await transport(insert)
        guard (200..<300).contains(status) || status == 409 else { throw SendError.rejected(status) }
    }
}
