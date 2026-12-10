//
//  OwnerQuestionViews.swift
//  Kea
//
//  The ask flow inside the private brief reader: `OwnerAskEntry` (entry row), `OwnerAskSheet` (question
//  composer and thread), `OwnerQuestionTurnView` / `OwnerAnswerView` (one question and its cited answer)
//  and status words. State lives in OwnerQuestionStore. The FOUNDATION block (`OwnerAnswerPresentation`)
//  is extracted by test scripts.
//  Design: docs/design/analyst.md
//  Design: docs/ui/kea-analyst.md
//

import SwiftUI
import UIKit

// BEGIN FOUNDATION QUESTION PRESENTATION
/// Source routes and copy payloads, shared by the view and authored Foundation checks.
/// An insufficient answer offers exploration routes without inventing answer citations.
enum OwnerAnswerPresentation {
    struct SourceRoute {
        let source: OwnerDraftSource
        let quotes: [String]
    }

    static func matches(_ answer: OwnerQuestionAnswer, draft: OwnerDraft) -> Bool {
        exact(answer.symbol, draft.company.symbol) && exact(answer.versionId, draft.versionId)
    }

    static func sourceRoutes(_ answer: OwnerQuestionAnswer, draft: OwnerDraft) -> [SourceRoute] {
        guard matches(answer, draft: draft) else { return [] }
        let recovery = answer.answerStatus == .insufficientEvidence
        // Listed in this draft's own source order, the order its E1, E2… labels follow, never in
        // citation order or by sorting opaque ids. Only sources the answer cites are listed.
        let cited = Set(answer.citedEvidenceIDs.map { Data($0.utf8) })
        let ids = draft.sources.map(\.id).filter { recovery || cited.contains(Data($0.utf8)) }
        let points = answer.facts + answer.interpretations
        return ids.compactMap { id in
            guard let source = draft.sources.first(where: { exact($0.id, id) }) else { return nil }
            var seen = Set<Data>()
            let quotes = recovery ? [] : points.flatMap(\.citations).filter {
                exact($0.evidenceId, id) && exact($0.sourceVersion, source.sourceVersion)
            }.map(\.quote).filter { seen.insert(Data($0.utf8)).inserted }
            return SourceRoute(source: source, quotes: quotes)
        }
    }

    /// Copy the unchanged quotation with its recorded source and exact-version provenance.
    /// The caller rechecks live source access when the user actually invokes Copy.
    static func copyPayload(_ citation: OwnerQuestionCitation, draft: OwnerDraft, hasCurrentAccess: Bool) -> String? {
        guard hasCurrentAccess, !citation.quote.isEmpty,
              let source = draft.sources.first(where: { exact($0.id, citation.evidenceId) }),
              exact(source.sourceVersion, citation.sourceVersion), source.permissions.excerptDisplay,
              Data(source.excerpt.utf8).range(of: Data(citation.quote.utf8)) != nil else { return nil }
        return citation.quote + "\n\nSource: " + source.title + "\n" + source.url +
            "\nPublished: " + source.publishedAt + "\nRetrieved: " + source.retrievedAt +
            "\nEvidence: " + source.id + "\nSource version: " + source.sourceVersion + "\nResearch version: " + draft.versionId
    }

    private static func exact(_ left: String, _ right: String) -> Bool { Data(left.utf8) == Data(right.utf8) }
}
// END FOUNDATION QUESTION PRESENTATION

// Asking about one exact private research version.
//
// The entry sits in the reader; the conversation lives in a sheet so the brief stays where
// it was. Each answer is labeled AI-written and not reviewed, shows the exact quotes it rests
// on with their sources' dates, and is kept apart from the stored draft. Nothing is sent
// until the person taps Ask.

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
            SectionHeader(title: "Ask about this brief",
                          detail: "Get a private answer with citations from this brief's sources.")
            if let last = thread.turns.last ?? thread.history.last {
                Button(action: open) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        OwnerQuestionPhaseIcon(phase: last.phase)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(last.question).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            Text(OwnerQuestionPhaseText.short(last.phase)).font(.kea(.caption)).foregroundStyle(Palette.muted)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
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

/// Sheet for asking about one brief version. Reads capabilities on open (not on appear of the reader)
/// and shares the reader's "viewed source" marks.
struct OwnerAskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var owner: OwnerResearchStore
    @ObservedObject var questions: OwnerQuestionStore
    let draft: OwnerDraft
    /// Marks shared with the reader, so a source opened here shows as viewed there too.
    let viewed: Set<String>
    let markViewed: (String) -> Void

    @State private var evidence: OwnerEvidenceSelection?
    @State private var showHistory = false
    @FocusState private var editing: Bool

    private var key: (symbol: String, version: String) { (draft.company.symbol, draft.versionId) }
    private var thread: OwnerQuestionStore.Thread { questions.thread(key.symbol, key.version) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        scope
                        history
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
                    // Keep long answer/table layouts out of inherited scroll animation.
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { proxy.scrollTo(thread.turns.last?.id ?? "composer", anchor: .top) }
                }
            }
            .canvasBackground()
            // Sheets own their source-label scope; presentation need not inherit the reader's environment.
            .environment(\.evidenceLabels, draft.evidenceLabels)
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
        var seen = Set<Data>()
        evidence = .init(evidenceID: evidenceID, quotes: quotes.filter { seen.insert(Data($0.utf8)).inserted })
    }

    /// Which exact research the answers come from.
    private var scope: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                metaLine([draft.company.symbol, draft.company.name], emphasizeFirst: true)
                    .font(.kea(.caption)).foregroundStyle(Palette.muted)
                Text(draft.draft.title).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                Text("Prepared \(ownerClock(draft.provenance.completedAt))")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            Text("AI-generated answers use only this version's \(draft.sources.count) source \(draft.sources.count == 1 ? "excerpt" : "excerpts"). Human review is unverified.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Text("This conversation lasts for the current connection. You can save the brief and its evidence.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var composer: some View {
        switch questions.availability {
        case .unknown, .checking:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking whether the owner server answers questions…").font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
        case .disabled:
            VStack(alignment: .leading, spacing: 10) {
                unavailable("Questions are not turned on for this owner server. Read the cited sources in the brief or open the original filing.")
                Button("Check question availability") { questions.prepare(force: true) }
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Checks whether questions are turned on for this server. It does not send a question.")
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                unavailable(message)
                Button("Try again") { questions.prepare() }.buttonStyle(SecondaryButtonStyle())
            }
        case .enabled(let limit):
            if thread.turns.count >= OwnerQuestionStore.maxTurns {
                if questions.canStartNewQuestion(symbol: key.symbol, versionID: key.version) {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("New question") {
                            if questions.startNewQuestion(symbol: key.symbol, versionID: key.version) {
                                showHistory = false
                                editing = true
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .accessibilityHint("Keeps completed answers in session history and opens an empty field. Nothing is sent.")
                        Text("Earlier completed questions stay in this session's history. Nothing is sent until you tap Ask.")
                            .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    NoticeView(text: "An earlier request is unresolved. Keep its identity and use the recovery actions above when available, or return to the brief's sources.", symbol: "clock")
                }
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
        let another = !thread.turns.isEmpty || !thread.history.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Text(another ? "Another question" : "Your question").font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Text(another ? "Each question stands on its own. Earlier questions and answers are not sent with it."
                         : "Each question stands on its own.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            if thread.turns.isEmpty, thread.text.isEmpty, block == .invalid {
                Button("Explain this brief") {
                    // Recheck at the tap: a late render must not overwrite text or an
                    // unresolved turn, or prefill after this connection became unavailable.
                    guard thread.turns.isEmpty, thread.text.isEmpty,
                          questions.submitBlock(symbol: key.symbol, versionID: key.version) == .invalid else { return }
                    questions.setText("What is the main supported contrast in these excerpts, and what should I avoid concluding from them?",
                                      symbol: key.symbol, versionID: key.version)
                }
                .buttonStyle(SecondaryButtonStyle())
                .accessibilityHint("Fills an editable question in the field. Nothing is sent until you tap Ask.")
            }
            if !another, !draft.draft.questions.isEmpty, thread.text.isEmpty {
                suggestions
            }
            TextField("Ask about this version's sources", text: text, axis: .vertical)
                .lineLimit(3...8)
                .focused($editing)
                .font(.kea(.body))
                .padding(12)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(editing ? Palette.focus.opacity(0.6) : Palette.hairline, lineWidth: 1))
                .accessibilityHint("Up to \(limit) characters. Nothing is sent until you tap Ask.")
            HStack(alignment: .firstTextBaseline) {
                Text(count > limit ? "\(count - limit) over the \(limit) limit" : "\(count) of \(limit)")
                    .font(.kea(.caption)).monospacedDigit()
                    .foregroundStyle(count > limit ? Palette.caution : Palette.muted)
                Spacer()
                if block == .busy {
                    Text("Resolve the request above before asking another").font(.kea(.caption)).foregroundStyle(Palette.muted)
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
            Text("Or start from a question stored with this brief").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            ForEach(Array(draft.draft.questions.prefix(4).enumerated()), id: \.offset) { _, suggestion in
                Button {
                    questions.setText(suggestion, symbol: key.symbol, versionID: key.version)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "arrow.turn.down.right").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                        Text(suggestion).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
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

    @ViewBuilder private var history: some View {
        if !thread.history.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { showHistory.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("Earlier questions · \(thread.history.count)").font(.kea(.subheadline, weight: .semibold))
                        Image(systemName: showHistory ? "chevron.up" : "chevron.down").font(.kea(.caption))
                    }
                    .foregroundStyle(Palette.ink).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityValue(showHistory ? "Expanded" : "Collapsed")
                Text("Latest \(OwnerQuestionStore.maxCompletedTurns) completed questions for this version, in memory for this connection only.")
                    .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                if showHistory {
                    ForEach(thread.history) { turn in
                        OwnerQuestionTurnView(turn: turn, draft: draft, viewed: viewed,
                                              openEvidence: { id, quotes in open(id, quotes: quotes) },
                                              resend: {}, checkAgain: {}, askAgain: {}, edit: {}, isHistorical: true)
                    }
                }
            }
            .transaction { $0.animation = nil; $0.disablesAnimations = true }
        }
    }
}

// MARK: - One question and its answer

/// One question row with its phase and, once final, its answer or recovery action.
struct OwnerQuestionTurnView: View {
    let turn: OwnerQuestionStore.Turn
    let draft: OwnerDraft
    let viewed: Set<String>
    let openEvidence: (String, [String]) -> Void
    let resend: () -> Void
    let checkAgain: () -> Void
    let askAgain: () -> Void
    let edit: () -> Void
    var isHistorical = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Kicker(text: "You asked · \(turn.askedAt.formatted(date: .omitted, time: .shortened))")
                Text(turn.question).font(.kea(.body, weight: .semibold)).foregroundStyle(Palette.ink)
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
                Text(OwnerQuestionPhaseText.short(turn.phase)).font(.kea(.footnote)).foregroundStyle(Palette.muted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            Text("You can close this sheet and keep reading. The answer stays here.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        case .answered, .insufficientEvidence:
            if let answer = turn.answer { OwnerAnswerView(answer: answer, draft: draft, viewed: viewed, openEvidence: openEvidence) }
        case .failed(let text):
            NoticeView(text: text, symbol: "exclamationmark.triangle", tone: .caution)
            if !isHistorical {
                Button("Ask again", action: askAgain).buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Sends the same question as a new request. Nothing is retried on its own.")
            }
        case .blocked(let text):
            NoticeView(text: text, symbol: "hand.raised", tone: .caution)
        case .notSent(let text):
            NoticeView(text: text, symbol: "wifi.exclamationmark", tone: .caution)
            HStack(spacing: 10) {
                Button("Send again", action: resend).buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Sends with the same request id, so it can't run twice")
                Button("Use text later", action: edit).buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Copies the question to the field. The unresolved request and its identity stay above.")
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

/// An answer about one exact version: qualified interpretations and source chips first,
/// with complete unchanged source statements and supporting quotes one tap away, then
/// the server's fixed limitations, the cited sources with their own dates, and how it was made.
struct OwnerAnswerView: View {
    @EnvironmentObject private var owner: OwnerResearchStore
    let answer: OwnerQuestionAnswer
    let draft: OwnerDraft
    let viewed: Set<String>
    let openEvidence: (String, [String]) -> Void
    @State private var openQuotes: Set<Int> = []
    @State private var showRecord = false
    @State private var showSourceSupport = false

    var body: some View {
        if !OwnerAnswerPresentation.matches(answer, draft: draft) {
            NoticeView(text: "This answer does not match the open private version. Return to the brief and reopen its question.",
                       symbol: "xmark.shield", tone: .caution)
        } else if owner.availableDraft(draft) == nil {
            // Answer text rests on the same source access as the brief.
            NoticeView(text: "Access to this version's sources has ended, so the answer text is no longer shown. Nothing was deleted.",
                       symbol: "lock", tone: .caution)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            Kicker(text: answer.answerStatus == .answered ? "Answer from this exact version"
                                                          : "These excerpts don't establish an answer",
                   tint: Palette.caution)
            if !answer.interpretations.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Possible interpretation").font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(Array(answer.interpretations.enumerated()), id: \.offset) { index, point in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(point.text).font(.kea(.body)).foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                            if let qualifier = point.qualifier {
                                Text(qualifier).font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                            }
                            chips(point, kind: "Interpretation")
                            supportingQuotes(point, index: index)
                        }
                        .padding(.vertical, 4)
                        if index < answer.interpretations.count - 1 { Hairline() }
                    }
                }
            }
            if answer.interpretations.isEmpty, !answer.facts.isEmpty {
                Text("This answer consists of the quoted source statements below.")
                    .font(.kea(.subheadline)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
            quotedSourceSupport
            if !answer.limitations.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(answer.limitations.enumerated()), id: \.offset) { _, line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "circle.dashed").font(.kea(.caption)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                            Text(line).font(.kea(.footnote)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            citedSources
            record
        }
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }

    @ViewBuilder private var quotedSourceSupport: some View {
        if !answer.facts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { showSourceSupport.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text("Quoted source support").font(.kea(.footnote, weight: .semibold))
                        Image(systemName: showSourceSupport ? "chevron.up" : "chevron.down").font(.kea(.caption2, weight: .bold))
                    }
                    .foregroundStyle(Palette.ink).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityValue(showSourceSupport ? "Expanded" : "Collapsed")
                .accessibilityHint("Shows every complete source statement and its citation buttons")
                if showSourceSupport {
                    ForEach(Array(answer.facts.enumerated()), id: \.offset) { index, fact in
                        VStack(alignment: .leading, spacing: 4) {
                            quotation(fact.text, citation: fact.citations.first, font: .subheadline,
                                      spokenPrefix: "Source statement, exact quote")
                            chips(fact, kind: "Source statement")
                        }
                        .padding(.vertical, 4)
                        if index < answer.facts.count - 1 { Hairline() }
                    }
                    copyHint(answer.facts.flatMap(\.citations))
                }
            }
        }
    }

    private func chips(_ point: OwnerAnswerPoint, kind: String) -> some View {
        FlowLayout(spacing: 6) {
            Text(kind).font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                .frame(minHeight: 44).accessibilityHidden(true)
            ForEach(point.evidenceIDs, id: \.self) { id in
                EvidenceToken(id: id, viewed: viewed.contains(id)) { openEvidence(id, point.quotes(for: id)) }
            }
        }
    }

    /// The complete quotes an interpretation rests on, opened in one step like the reader's.
    @ViewBuilder private func supportingQuotes(_ point: OwnerAnswerPoint, index: Int) -> some View {
        let isOpen = openQuotes.contains(index)
        let lines = point.citations.count == 1 ? "source quotation" : "\(point.citations.count) source quotations"
        Button {
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if isOpen { openQuotes.remove(index) } else { openQuotes.insert(index) }
            }
        } label: {
            HStack(spacing: 8) {
                Text(isOpen ? "Hide the \(lines) it rests on" : "Show the \(lines) it rests on")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(.kea(.caption2, weight: .bold))
                    .foregroundStyle(Palette.muted).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
        if isOpen {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(point.citations.enumerated()), id: \.offset) { _, citation in
                    let from = draft.evidenceLabel(citation.evidenceId) + (viewed.contains(citation.evidenceId) ? " · viewed" : "")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("From \(from)").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                        quotation(citation.quote, citation: citation, font: .footnote, spokenPrefix: "Quoted source line from \(from)")
                    }
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 2) }
                }
                copyHint(point.citations)
            }
        }
    }

    @ViewBuilder private func copyHint(_ citations: [OwnerQuestionCitation]) -> some View {
        if citations.contains(where: { OwnerAnswerPresentation.copyPayload($0, draft: draft, hasCurrentAccess: owner.availableDraft(draft) != nil) != nil }) {
            Text("Touch and hold a quotation to copy it with its source.")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func quotation(_ text: String, citation: OwnerQuestionCitation?, font: Font, spokenPrefix: String) -> some View {
        let canCopy = citation.map { Data($0.quote.utf8) == Data(text.utf8) &&
            OwnerAnswerPresentation.copyPayload($0, draft: draft, hasCurrentAccess: owner.availableDraft(draft) != nil) != nil } ?? false
        return OwnerQuotedText(text: text, font: font, spokenPrefix: spokenPrefix)
            .contextMenu {
                if canCopy, let citation {
                    Button {
                        guard let payload = OwnerAnswerPresentation.copyPayload(citation, draft: draft,
                            hasCurrentAccess: owner.availableDraft(draft) != nil) else { return }
                        UIPasteboard.general.setItems([["public.utf8-plain-text": payload]], options: [.localOnly: true])
                    } label: {
                        Label("Copy quotation with source", systemImage: "doc.on.doc")
                    }
                    .accessibilityHint("Copies the exact quotation, original source link, recorded dates and version identifiers. It stays on this device's clipboard.")
                }
            }
            .accessibilityHint(canCopy ? "Touch and hold to copy the exact quotation with its source" : "Use the source citation to inspect its context and original filing")
    }

    private var citedSources: some View {
        let routes = OwnerAnswerPresentation.sourceRoutes(answer, draft: draft)
        let recovery = answer.answerStatus == .insufficientEvidence
        return VStack(alignment: .leading, spacing: 0) {
            if !routes.isEmpty {
                Text(recovery ? "Explore this brief's excerpts" : "Cited from")
                    .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 2)
                if recovery {
                    Text("These excerpts did not establish an answer to your question. Open one to inspect its context or original filing. The evidence sheet retains the brief's existing source highlights.")
                        .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                }
            }
            ForEach(routes, id: \.source.id) { route in
                    let source = route.source
                    let id = source.id
                    Button { openEvidence(id, route.quotes) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text(draft.evidenceLabel(id)).font(.mono(.footnote, weight: .semibold))
                                .foregroundStyle(viewed.contains(id) ? Palette.muted : Palette.focus)
                                .frame(minWidth: 28, alignment: .leading).fixedSize()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(source.title).font(.kea(.subheadline)).foregroundStyle(Palette.ink)
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                Text("Published \(ownerClock(source.publishedAt)) · Retrieved \(ownerClock(source.retrievedAt))")
                                    .font(.kea(.caption)).foregroundStyle(Palette.muted).monospacedDigit()
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.faint).accessibilityHidden(true)
                        }
                        .padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint(recovery ? "Opens an available source excerpt and its original link. This source did not establish an answer."
                                               : "Opens the evidence sheet with the quoted lines highlighted")
                    if id != routes.last?.source.id { Hairline(inset: 38) }
            }
        }
    }

    private var record: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AI-generated · review unverified. Answered \(ownerClock(answer.provenance.completedAt)).")
                .font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            Button { showRecord.toggle() } label: {
                HStack(spacing: 8) {
                    Text("How this answer was made").font(.kea(.caption, weight: .semibold)).foregroundStyle(Palette.ink)
                    Image(systemName: showRecord ? "chevron.up" : "chevron.down").font(.kea(.caption2, weight: .bold)).foregroundStyle(Palette.muted).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showRecord ? "Expanded" : "Collapsed")
            if showRecord {
                VStack(spacing: 0) {
                    OwnerDetailRow(label: "Model", value: "\(answer.provenance.provider) · \(answer.provenance.model)")
                    OwnerDetailRow(label: "Started", value: ownerClock(answer.provenance.startedAt))
                    OwnerDetailRow(label: "Completed", value: ownerClock(answer.provenance.completedAt))
                    OwnerDetailRow(label: "Tokens", value: "\(answer.provenance.inputTokens) in · \(answer.provenance.outputTokens) out")
                    OwnerDetailRow(label: "Measured cost", value: "\(answer.provenance.measuredCostUsd) USD", mono: true)
                    OwnerDetailRow(label: "Version asked about", value: draft.versionId, mono: true)
                }
            }
        }
    }
}

// MARK: - Status words

/// Small status glyph for a question turn.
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

/// Short status wording for each question phase.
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
        case .notSent: "Delivery unconfirmed · tap to resend"
        case .lostContact: "Status unknown · tap to check"
        case .stillPending: "Still waiting · tap to check"
        case .rejected: "Answer not shown: failed verification"
        }
    }
}
