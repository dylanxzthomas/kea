//
//  FeedbackViews.swift
//  Kea
//
//  The problem reporter: shake anywhere (or Settings › Report a problem) to open `FeedbackSheet` with a
//  screenshot of the current screen. `FeedbackCenter` sends through FeedbackClient when signed in,
//  otherwise keeps the report in the outbox. Install with `.keaFeedbackReporter()` at the app root.
//  Design: docs/design/accounts-analytics-growth.md
//  Design: docs/ui/settings.md
//

import SwiftUI
import UIKit

// MARK: - Shake

/// Posted by the UIWindow shake override below.
extension Notification.Name {
    static let keaDeviceShaken = Notification.Name("kea.deviceShaken")
}

extension UIWindow {
    /// Shaking the phone anywhere in Kea opens the problem reporter.
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake { NotificationCenter.default.post(name: .keaDeviceShaken, object: nil) }
    }
}

// MARK: - Center

/// Opens the reporter, captures the screen it was opened over, and sends or keeps reports.
@MainActor
final class FeedbackCenter: ObservableObject {
    static let shared = FeedbackCenter()
    @Published var presented: FeedbackDraft?
    private let outbox = FeedbackOutbox(url: FeedbackOutbox.defaultURL)

    /// The reporter's starting state: kind, screen name, screenshot and what opened it.
    struct FeedbackDraft: Identifiable {
        let id = UUID()
        var kind: FeedbackReport.Kind
        let screen: String
        let screenshot: UIImage?
        let source: String
    }

    /// Captures the current screen first, so the screenshot shows what the user was looking at.
    func open(kind: FeedbackReport.Kind = .bug, source: String) {
        guard presented == nil else { return }
        presented = FeedbackDraft(kind: kind, screen: KeaScreenContext.current, screenshot: Self.captureScreen(), source: source)
        KeaTap.reportProblem.log(["source": .string(source)])
    }

    /// Renders the key window as an image.
    static func captureScreen() -> UIImage? {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return nil }
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds)
        return renderer.image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
    }

    /// Version, build, hardware model (from `uname`) and iOS version for a report.
    static func metadata(screen: String) -> FeedbackReport.Metadata {
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { buffer in
            String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
        }
        return .init(appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—",
                     build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—",
                     device: model, os: "iOS " + UIDevice.current.systemVersion, screen: screen)
    }

    enum Outcome: Equatable { case sent, savedForLater }

    /// Sends now when signed in; otherwise keeps it on this iPhone and sends after sign-in.
    func submit(_ report: FeedbackReport) async -> Outcome {
        KeaAnalytics.shared.track("feedback_submitted", ["kind": .string(report.kind.rawValue),
                                                          "screen": .string(report.metadata.screen),
                                                          "has_screenshot": .bool(report.screenshot != nil)])
        if await send(report) { return .sent }
        try? outbox.add(report)
        return .savedForLater
    }

    /// Sends anything that was kept while signed out or offline.
    func sendWaiting() async {
        for report in outbox.load() where await send(report) {
            try? outbox.remove(report.id)
        }
    }

    private func send(_ report: FeedbackReport) async -> Bool {
        let config = KeaConfig.shared
        guard config.accountsEnabled, let url = config.supabaseURL, let anon = config.supabaseAnonKey,
              let userID = KeaAccountHooks.shared.userID, let token = await KeaAccountHooks.shared.accessToken?() else { return false }
        let client = FeedbackClient(baseURL: url, anonKey: anon, transport: AnalyticsHTTP.live)
        do { try await client.send(report, token: token, userID: userID); return true }
        catch { return false }
    }
}

// MARK: - Host

/// Listens for shakes and presents the reporter sheet.
private struct FeedbackHost: ViewModifier {
    @ObservedObject private var center = FeedbackCenter.shared
    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .keaDeviceShaken)) { _ in center.open(source: "shake") }
            .sheet(item: $center.presented) { draft in FeedbackSheet(draft: draft) }
    }
}

extension View {
    /// Install once at the app root: shake to report, and the reporter sheet itself.
    func keaFeedbackReporter() -> some View { modifier(FeedbackHost()) }
}

// MARK: - Sheet

/// The report form for one draft.
private struct FeedbackSheet: View {
    let draft: FeedbackCenter.FeedbackDraft
    @Environment(\.dismiss) private var dismiss
    @State private var kind: FeedbackReport.Kind
    @State private var text = ""
    @State private var includeScreenshot = true
    @State private var sending = false
    @State private var outcome: FeedbackCenter.Outcome?
    @FocusState private var writing: Bool

    init(draft: FeedbackCenter.FeedbackDraft) {
        self.draft = draft
        _kind = State(initialValue: draft.kind)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let outcome { done(outcome) } else { form }
                }
                .padding(18)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Palette.canvas.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(28)
        .presentationBackground(Palette.canvas)
        .trackScreen("report_problem", ["source": .string(draft.source)])
    }

    private var header: some View {
        HStack(spacing: 12) {
            KeaBirdAvatar(size: 34, mood: outcome == nil ? .listening : .celebrating)
            VStack(alignment: .leading, spacing: 1) {
                Text(outcome == nil ? "Tell Kea's makers" : "Thank you").font(.display(.title3)).foregroundStyle(Palette.ink)
                Text("From \(draft.screen.replacingOccurrences(of: "_", with: " "))").font(.kea(.caption)).foregroundStyle(Palette.muted)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    .frame(width: 40, height: 40).background(Palette.surface, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 8)
    }

    @ViewBuilder private var form: some View {
        HStack(spacing: 8) {
            ForEach(FeedbackReport.Kind.allCases, id: \.self) { option in
                Button { kind = option } label: {
                    VStack(spacing: 6) {
                        Image(systemName: option.symbol).font(.system(size: 18, weight: .semibold))
                        Text(option.title).font(.kea(.caption, weight: .semibold)).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .foregroundStyle(kind == option ? Palette.ink : Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 76)
                    .background(kind == option ? Palette.raised : Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(kind == option ? AnalystStyle.ice.opacity(0.6) : Palette.hairline.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(kind == option ? .isSelected : [])
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(prompt.uppercased()).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            TextField(placeholder, text: $text, axis: .vertical)
                .font(.kea(.body))
                .lineLimit(5...12)
                .focused($writing)
                .padding(14)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(writing ? Palette.focus.opacity(0.6) : Palette.hairline.opacity(0.6), lineWidth: 1))
        }
        if let image = draft.screenshot {
            HStack(alignment: .top, spacing: 14) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(width: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .opacity(includeScreenshot ? 1 : 0.35)
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: $includeScreenshot) {
                        Text("Include this screenshot").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                    }
                    .tint(Palette.focus)
                    Text("It shows the screen you were on. Leave it out if anything private is visible.")
                        .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .surface(padding: 14)
        }
        Text("App version, device and the screen you were on are attached so we can reproduce it.")
            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        Button(action: submit) {
            HStack {
                if sending { ProgressView().tint(KeaBrand.ink) }
                Text(sending ? "Sending…" : "Send").font(.kea(.headline))
            }
            .foregroundStyle(KeaBrand.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(canSend ? AnalystStyle.ice : Palette.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canSend || sending)
    }

    private func done(_ outcome: FeedbackCenter.Outcome) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(outcome == .sent ? "Got it. Every report is read." : "Saved on this iPhone. It goes out as soon as you're signed in and online.")
                .font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            Button("Done") { dismiss() }
                .font(.kea(.headline)).foregroundStyle(KeaBrand.ink)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(AnalystStyle.ice, in: Capsule())
                .buttonStyle(.plain)
        }
    }

    private var prompt: String {
        switch kind {
        case .bug: "What happened?"
        case .idea: "What would make Kea better?"
        case .other: "What's on your mind?"
        }
    }

    private var placeholder: String {
        switch kind {
        case .bug: "What you tapped, what you expected, what you saw instead"
        case .idea: "The feature, and the problem it would solve for you"
        case .other: "Anything at all"
        }
    }

    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        guard canSend, !sending else { return }
        sending = true
        let shot = includeScreenshot ? draft.screenshot.flatMap { Self.jpeg($0) } : nil
        let report = FeedbackReport(kind: kind, text: text, metadata: FeedbackCenter.metadata(screen: draft.screen), screenshot: shot)
        Task {
            let result = await FeedbackCenter.shared.submit(report)
            sending = false
            outcome = result
        }
    }

    /// Long side at most 1,600 px, JPEG quality 0.6: legible, and small enough to upload on cellular.
    private static func jpeg(_ image: UIImage) -> Data? {
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        let factor = min(1, 1600 / max(longest, 1))
        let size = CGSize(width: image.size.width * image.scale * factor, height: image.size.height * image.scale * factor)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        return resized.jpegData(compressionQuality: 0.6)
    }
}
