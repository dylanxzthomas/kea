import SwiftUI

// Asking about one exact private research version.
//
// The entry sits in the reader; the conversation lives in a sheet so the brief stays where
// it was. Each answer is labeled AI-written and not reviewed, shows the exact quotes it rests
// on with their sources' dates, and is kept apart from the stored draft. Nothing is sent
// until the person taps Ask.

private struct OwnerQuestionsKey: EnvironmentKey {
    static let defaultValue: OwnerQuestionStore? = nil
}

extension EnvironmentValues {
    /// The question store for the current owner session. Absent means the reader shows no
    /// entry and keeps its existing source routes.
    var ownerQuestions: OwnerQuestionStore? {
        get { self[OwnerQuestionsKey.self] }
        set { self[OwnerQuestionsKey.self] = newValue }
    }
}

// MARK: - Entry in the reader

/// A compact entry: one line about scope, and the latest question's status once there is one.
struct OwnerAskEntry: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    @ObservedObject var questions: OwnerQuestionStore
    let draft: OwnerDraft
    let open: () -> Void

    var body: some View {
        let thread = questions.thread(draft.company.symbol, draft.versionId)
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(kicker: "Private · answers are AI-written and not reviewed", title: "Ask about this brief",
                          detail: "Answers use only this version's \(draft.sources.count) acquired \(draft.sources.count == 1 ? "excerpt" : "excerpts") and cite them. The brief itself doesn't change.")
            if let last = thread.turns.last {
                Button(action: open) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        OwnerQuestionPhaseIcon(phase: last.phase)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(last.question).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Text(OwnerQuestionPhaseText.short(last.phase)).font(.caption).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the question and its answer")
            } else {
                Button(action: open) { Label("Ask a question", systemImage: "text.bubble") }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Opens a sheet. Nothing is sent until you tap Ask.")
            }
        }
    }
}

// MARK: - Sheet

struct OwnerAskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var owner: OwnerResearchStore
    @ObservedObject var questions: OwnerQuestionStore
    let draft: OwnerDraft
    /// Marks shared with the reader, so a source opened here shows as viewed there too.
    let viewed: Set<String>
    let markViewed: (String) -> Void

    @State private var evidence: OwnerEvidenceSelection?
    @FocusState private var editing: Bool

    private var key: (symbol: String, version: String) { (draft.company.symbol, draft.versionId) }
    private var thread: OwnerQuestionStore.Thread { questions.thread(key.symbol, key.version) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        scope
                        ForEach(thread.turns) { turn in
                            OwnerQuestionTurnView(turn: turn, draft: draft, viewed: viewed,
                                                  openEvidence: { id, quotes in open(id, quotes: quotes) },
                                                  resend: { questions.resend(turn.id, draft: draft) },
                                                  checkAgain: { questions.checkAgain(turn.id, draft: draft) },
                                                  askAgain: { questions.askAgain(turn.id, draft: draft) },
                                                  edit: { questions.edit(turn.id, symbol: key.symbol, versionID: key.version) })
                                .id(turn.id)
                        }
                        composer.id("composer")
                    }
                    .padding(20)
                    .readableWidth(640)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: thread.turns.count) { _, _ in
                    guard let last = thread.turns.last else { return }
                    withMotion(reduceMotion: reduceMotion) { proxy.scrollTo(last.id, anchor: .top) }
                }
            }
            .canvasBackground()
            .navigationTitle("Ask about this brief")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(item: $evidence) { selection in
            OwnerEvidenceSheet(draft: draft, startID: selection.evidenceID, focusQuotes: selection.quotes, onViewed: markViewed)
        }
        // An explicit open of this sheet is the only thing that reads whether questions exist.
        .onAppear { questions.prepare() }
    }

    private func open(_ evidenceID: String, quotes: [String]) {
        var seen = Set<String>()
        evidence = .init(evidenceID: evidenceID, quotes: quotes.filter { seen.insert($0).inserted })
    }

    /// Which exact research the answers come from.
    private var scope: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                CompanyMark(symbol: draft.company.symbol, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(draft.draft.title).font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(draft.company.symbol) · AI draft generated \(ownerClock(draft.provenance.completedAt))")
                        .font(.caption).foregroundStyle(Palette.muted).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            Text("Answers use only this version's \(draft.sources.count) acquired \(draft.sources.count == 1 ? "excerpt" : "excerpts"), not the full filing, other versions or the web. Every answer is AI-written, private and not reviewed, and is kept apart from the brief.")
                .font(.footnote).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var composer: some View {
        switch questions.availability {
        case .unknown, .checking:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking whether the owner server answers questions…").font(.footnote).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
        case .disabled:
            unavailable("Questions are not turned on for this owner server. Read the cited sources in the brief or open the original filing.")
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                unavailable(message)
                Button("Try again") { questions.prepare() }.buttonStyle(SecondaryButtonStyle())
            }
        case .enabled(let limit):
            if thread.turns.count >= OwnerQuestionStore.maxTurns {
                NoticeView(text: "One question and one follow-up per brief in a session. Open the evidence above, or the original filing, to go further.", symbol: "checkmark.circle")
            } else {
                editor(limit: limit)
            }
        }
    }

    private func unavailable(_ text: String) -> some View {
        NoticeView(text: text, symbol: "text.bubble", tone: .caution)
    }

    private func editor(limit: Int) -> some View {
        let text = Binding(get: { thread.text }, set: { questions.setText($0, symbol: key.symbol, versionID: key.version) })
        let count = thread.text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        let block = questions.submitBlock(symbol: key.symbol, versionID: key.version)
        let followUp = !thread.turns.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Text(followUp ? "Follow-up question" : "Your question").font(.subheadline.weight(.semibold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            if followUp {
                Text("Sent on its own. The earlier question and answer are not sent with it.")
                    .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !followUp, !draft.draft.questions.isEmpty, thread.text.isEmpty {
                suggestions
            }
            TextField("Ask about this version's sources", text: text, axis: .vertical)
                .lineLimit(3...8)
                .focused($editing)
                .font(.body)
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(editing ? Palette.focus.opacity(0.6) : Palette.hairline, lineWidth: 1))
                .accessibilityHint("Up to \(limit) characters. Nothing is sent until you tap Ask.")
            HStack(alignment: .firstTextBaseline) {
                Text(count > limit ? "\(count - limit) over the \(limit) limit" : "\(count) of \(limit)")
                    .font(.caption).monospacedDigit()
                    .foregroundStyle(count > limit ? Palette.caution : Palette.muted)
                Spacer()
                if block == .busy {
                    Text("Waiting for the current answer").font(.caption).foregroundStyle(Palette.muted)
                }
            }
            Button {
                editing = false
                questions.submit(draft: draft)
            } label: {
                Label("Ask", systemImage: "paperplane")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(block != nil)
            .opacity(block == nil ? 1 : 0.45)
            .accessibilityHint("Sends this one question about this version to your owner server")
        }
    }

    /// Stored with the draft by its model. A tap fills the field; it never sends.
    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Or start from a question stored with this brief").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
            ForEach(Array(draft.draft.questions.prefix(4).enumerated()), id: \.offset) { _, suggestion in
                Button {
                    questions.setText(suggestion, symbol: key.symbol, versionID: key.version)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.caption).foregroundStyle(Palette.muted).accessibilityHidden(true)
                        Text(suggestion).font(.subheadline).foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Puts this question in the field. It is not sent yet.")
            }
        }
    }
}

// MARK: - One question and its answer

struct OwnerQuestionTurnView: View {
    let turn: OwnerQuestionStore.Turn
    let draft: OwnerDraft
    let viewed: Set<String>
    let openEvidence: (String, [String]) -> Void
    let resend: () -> Void
    let checkAgain: () -> Void
    let askAgain: () -> Void
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Kicker(text: "You asked · \(turn.askedAt.formatted(date: .omitted, time: .shortened))")
                Text(turn.question).font(.body.weight(.semibold)).foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .accessibilityElement(children: .combine)
            status
        }
        .padding(.leading, 12)
        .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
    }

    @ViewBuilder private var status: some View {
        switch turn.phase {
        case .sending, .queued, .running:
            HStack(spacing: 10) {
                ProgressView()
                Text(OwnerQuestionPhaseText.short(turn.phase)).font(.footnote).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            Text("You can close this sheet and keep reading. The answer stays here.")
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        case .answered, .insufficientEvidence:
            if let answer = turn.answer { OwnerAnswerView(answer: answer, draft: draft, viewed: viewed, openEvidence: openEvidence) }
        case .failed(let text, let retryable):
            NoticeView(text: text, symbol: "exclamationmark.triangle", tone: .caution)
            if retryable {
                Button("Ask again", action: askAgain).buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Sends the same question as a new request")
            }
        case .blocked(let text):
            NoticeView(text: text, symbol: "hand.raised", tone: .caution)
        case .notSent(let text):
            NoticeView(text: text, symbol: "wifi.exclamationmark", tone: .caution)
            HStack(spacing: 10) {
                Button("Send again", action: resend).buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Sends with the same request id, so it can't run twice")
                Button("Edit", action: edit).buttonStyle(SecondaryButtonStyle())
            }
        case .lostContact(let text):
            NoticeView(text: text + " The question may still be answered.", symbol: "wifi.exclamationmark", tone: .caution)
            Button("Check status", action: checkAgain).buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Reads this question's status. It is not sent again.")
        case .stillPending:
            NoticeView(text: "Still waiting for the answer. It keeps running on the owner server.", symbol: "clock")
            Button("Check status", action: checkAgain).buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Reads this question's status. It is not sent again.")
        case .rejected(let text):
            NoticeView(text: text, symbol: "xmark.shield", tone: .caution)
        }
    }
}

/// An answer: AI-written paragraphs, each followed by the source chips it rests on, then what
/// the sources don't cover, then the cited sources with their own dates.
struct OwnerAnswerView: View {
    let answer: OwnerQuestionAnswer
    let draft: OwnerDraft
    let viewed: Set<String>
    let openEvidence: (String, [String]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Kicker(text: answer.outcome == .answered ? "Answer · AI-written · not reviewed" : "The sources don't settle this · AI-written · not reviewed",
                   tint: Palette.caution)
            ForEach(Array(answer.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                VStack(alignment: .leading, spacing: 6) {
                    Text(paragraph.text).font(.body).foregroundStyle(Palette.ink)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    FlowLayout(spacing: 6) {
                        Text("Rests on").font(.caption.weight(.semibold)).foregroundStyle(Palette.muted)
                            .frame(minHeight: 44).accessibilityHidden(true)
                        ForEach(paragraph.evidenceIDs, id: \.self) { id in
                            EvidenceToken(id: id, viewed: viewed.contains(id)) { openEvidence(id, paragraph.quotes(for: id)) }
                        }
                    }
                }
            }
            if !answer.missing.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(answer.outcome == .answered ? "Not covered by these sources" : "What this version's sources don't show")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink)
                    ForEach(Array(answer.missing.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "circle.dashed").font(.caption).foregroundStyle(Palette.muted).accessibilityHidden(true)
                            Text(line).font(.footnote).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            citedSources
            Text("Written by \(answer.model) at \(ownerClock(answer.generatedAt)) from this version only. Not a forecast or advice; check the quoted lines and the original before relying on it.")
                .font(.caption).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var citedSources: some View {
        let ids = answer.citedEvidenceIDs
        return VStack(alignment: .leading, spacing: 0) {
            if !ids.isEmpty {
                Text("Cited from").font(.footnote.weight(.semibold)).foregroundStyle(Palette.ink).padding(.bottom, 2)
            }
            ForEach(ids, id: \.self) { id in
                if let source = draft.source(id) {
                    Button { openEvidence(id, answer.paragraphs.flatMap { $0.quotes(for: id) }) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text(draft.evidenceLabel(id)).font(.mono(.footnote, weight: .semibold))
                                .foregroundStyle(viewed.contains(id) ? Palette.muted : Palette.focus)
                                .frame(minWidth: 28, alignment: .leading).fixedSize()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title).font(.subheadline).foregroundStyle(Palette.ink)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Text("Published \(ownerClock(source.publishedAt)) · Retrieved \(ownerClock(source.retrievedAt))")
                                    .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Opens the evidence sheet with the quoted lines highlighted")
                    if id != ids.last { Hairline(inset: 38) }
                }
            }
        }
    }
}

// MARK: - Status words

struct OwnerQuestionPhaseIcon: View {
    let phase: OwnerQuestionStore.Phase
    var body: some View {
        Group {
            switch phase {
            case .sending, .queued, .running: ProgressView().controlSize(.small)
            case .answered: Image(systemName: "text.bubble.fill").foregroundStyle(Palette.ink)
            case .insufficientEvidence: Image(systemName: "questionmark.bubble").foregroundStyle(Palette.muted)
            case .stillPending: Image(systemName: "clock").foregroundStyle(Palette.muted)
            default: Image(systemName: "exclamationmark.bubble").foregroundStyle(Palette.caution)
            }
        }
        .frame(width: 20)
        .accessibilityHidden(true)
    }
}

enum OwnerQuestionPhaseText {
    static func short(_ phase: OwnerQuestionStore.Phase) -> String {
        switch phase {
        case .sending: "Sending…"
        case .queued: "Waiting to start on the owner server…"
        case .running: "Reading this version's sources…"
        case .answered: "Answered · AI-written, not reviewed"
        case .insufficientEvidence: "The sources don't settle this"
        case .failed: "Not answered"
        case .blocked: "Not run"
        case .notSent: "Not sent · tap to retry"
        case .lostContact: "Status unknown · tap to check"
        case .stillPending: "Still waiting · tap to check"
        case .rejected: "Answer not shown: failed verification"
        }
    }
}
