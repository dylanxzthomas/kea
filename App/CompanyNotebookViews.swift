//
//  CompanyNotebookViews.swift
//  Kea
//
//  Private company notes. `CompanyNote` and `CompanyNotebook` are the stored model (one JSON file
//  in Application Support, separate personal and sample notebooks), `CompanyNotebookStore` loads and
//  saves it, and the views list, show and edit notes for a company. Notes never leave the device.
//  Design: docs/design/company-research.md
//  Design: docs/ui/company.md
//

import Foundation
import Combine

// MARK: - Identity

/// A note belongs to one exact ticker *and* one SEC issuer number. Share classes of the
/// same issuer (GOOG and GOOGL) never merge, and a ticker that later names a different
/// issuer never inherits the earlier issuer's notes.
struct CompanyNoteIdentity: Codable, Hashable {
    let symbol: String
    /// Ten-digit, zero-padded SEC central index key.
    let cik: String

    init?(symbol: String, cik: String) {
        let ticker = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let digits = cik.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ticker.range(of: #"\A[A-Z][A-Z0-9.-]{0,14}\z"#, options: .regularExpression) != nil,
              digits.range(of: #"\A[0-9]{1,10}\z"#, options: .regularExpression) != nil,
              digits.contains(where: { $0 != "0" }) else { return nil }
        self.symbol = ticker
        self.cik = String(repeating: "0", count: 10 - digits.count) + digits
    }

    init?(_ company: ResearchCompany) { self.init(symbol: company.symbol, cik: company.cik) }

    func sameIssuer(as other: CompanyNoteIdentity) -> Bool { cik == other.cik }

    private enum CodingKeys: String, CodingKey { case symbol, cik }

    /// Stored identities must already be canonical; nothing is silently re-keyed on read.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let symbol = try container.decode(String.self, forKey: .symbol)
        let cik = try container.decode(String.self, forKey: .cik)
        guard let canonical = CompanyNoteIdentity(symbol: symbol, cik: cik), canonical.symbol == symbol, canonical.cik == cik else {
            throw DecodingError.dataCorruptedError(forKey: .symbol, in: container, debugDescription: "Non-canonical note identity")
        }
        self = canonical
    }
}

// MARK: - Notes

struct CompanyNote: Codable, Equatable, Identifiable {
    struct SourceLink: Codable, Equatable, Identifiable {
        let id: UUID
        var label: String
        /// The original source address exactly as the user entered it (trimmed only).
        var url: String
    }

    static let thesisLimit = 600
    static let lineLimit = 280
    static let labelLimit = 120
    static let linkLimit = 12
    static let listLimit = 12

    let id: UUID
    let identity: CompanyNoteIdentity
    /// Company name at the time of writing, so the note reads offline without a directory.
    var companyName: String
    var thesis: String
    var evidence: [SourceLink]
    var criteria: [String]
    var questions: [String]
    let createdAt: Date
    var editedAt: Date

    var valid: Bool {
        let name = companyName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = criteria + questions
        return !name.isEmpty && companyName.count <= 200
            && Self.trimmed(thesis) == thesis && !thesis.isEmpty && thesis.count <= Self.thesisLimit
            && evidence.count <= Self.linkLimit && criteria.count <= Self.listLimit && questions.count <= Self.listLimit
            && Set(evidence.map(\.id)).count == evidence.count
            && evidence.allSatisfy { Self.trimmed($0.label) == $0.label && $0.label.count <= Self.labelLimit && Self.checkSource($0.url) == .valid }
            && lines.allSatisfy { Self.trimmed($0) == $0 && !$0.isEmpty && $0.count <= Self.lineLimit }
            && editedAt >= createdAt
    }

    var content: [String] { [thesis] + criteria + questions + evidence.flatMap { [$0.label, $0.url] } }

    func matches(_ query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return ([identity.symbol, identity.cik, companyName] + content).contains { $0.localizedCaseInsensitiveContains(query) }
    }

    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: Source links

    enum SourceCheck: Equatable {
        case valid, empty, tooLong, notHTTPS, credentials, malformed

        var message: String? {
            switch self {
            case .valid: return nil
            case .empty: return "Add the source address."
            case .tooLong: return "This address is too long to keep."
            case .notHTTPS: return "Use the original https:// address."
            case .credentials: return "Remove the sign-in details from this address."
            case .malformed: return "This isn’t a complete web address."
            }
        }
    }

    /// Evidence must point at an original public https source. The text is kept exactly,
    /// never rewritten to a redirect, shortened or fetched.
    static func checkSource(_ text: String) -> SourceCheck {
        guard !text.isEmpty else { return .empty }
        guard text.count <= 2048 else { return .tooLong }
        guard !text.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) })
        else { return .malformed }
        guard text.lowercased().hasPrefix("https://") else { return .notHTTPS }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "https" else { return .malformed }
        guard parts.user == nil, parts.password == nil else { return .credentials }
        guard let host = parts.host?.lowercased(), !host.isEmpty, host.contains("."), !host.hasPrefix("."), !host.hasSuffix("."),
              !host.contains(".."), parts.port.map({ (1...65535).contains($0) }) ?? true,
              URL(string: text) != nil else { return .malformed }
        return .valid
    }
}

// MARK: - Editing

/// Editor state. Blank rows are ignored; everything else must validate before a save.
struct CompanyNoteDraft: Equatable {
    struct Link: Equatable, Identifiable {
        var id = UUID()
        var label = ""
        var url = ""
    }

    var thesis = ""
    var evidence: [Link] = []
    var criteria: [String] = []
    var questions: [String] = []

    init() {}

    init(_ note: CompanyNote) {
        thesis = note.thesis
        evidence = note.evidence.map { .init(id: $0.id, label: $0.label, url: $0.url) }
        criteria = note.criteria
        questions = note.questions
    }

    enum Problem: Equatable {
        case emptyThesis, longThesis, tooManyLinks, tooManyLines, longLine, longLabel
        case link(UUID, CompanyNote.SourceCheck)

        var message: String {
            switch self {
            case .emptyThesis: return "Write a short thesis."
            case .longThesis: return "Keep the thesis under \(CompanyNote.thesisLimit) characters."
            case .tooManyLinks: return "Keep up to \(CompanyNote.linkLimit) evidence links."
            case .tooManyLines: return "Keep up to \(CompanyNote.listLimit) criteria and \(CompanyNote.listLimit) questions."
            case .longLine: return "Keep each criterion and question under \(CompanyNote.lineLimit) characters."
            case .longLabel: return "Keep each link name under \(CompanyNote.labelLimit) characters."
            case .link(_, let check): return check.message ?? ""
            }
        }
    }

    private var links: [Link] {
        evidence.map { .init(id: $0.id, label: CompanyNote.trimmed($0.label), url: CompanyNote.trimmed($0.url)) }
            .filter { !$0.label.isEmpty || !$0.url.isEmpty }
    }

    private static func lines(_ values: [String]) -> [String] { values.map(CompanyNote.trimmed).filter { !$0.isEmpty } }

    var problems: [Problem] {
        var found: [Problem] = []
        let thesis = CompanyNote.trimmed(self.thesis)
        if thesis.isEmpty { found.append(.emptyThesis) }
        if thesis.count > CompanyNote.thesisLimit { found.append(.longThesis) }
        let links = self.links
        if links.count > CompanyNote.linkLimit { found.append(.tooManyLinks) }
        if links.contains(where: { $0.label.count > CompanyNote.labelLimit }) { found.append(.longLabel) }
        for link in links {
            let check = CompanyNote.checkSource(link.url)
            if check != .valid { found.append(.link(link.id, check)) }
        }
        let criteria = Self.lines(self.criteria), questions = Self.lines(self.questions)
        if criteria.count > CompanyNote.listLimit || questions.count > CompanyNote.listLimit { found.append(.tooManyLines) }
        if (criteria + questions).contains(where: { $0.count > CompanyNote.lineLimit }) { found.append(.longLine) }
        return found
    }

    func problem(for link: Link) -> CompanyNote.SourceCheck? {
        for case let .link(id, check) in problems where id == link.id { return check }
        return nil
    }

    /// Builds the stored note. An unchanged edit keeps its earlier edit time.
    func note(identity: CompanyNoteIdentity, companyName: String, replacing existing: CompanyNote?, now: Date) -> CompanyNote? {
        guard problems.isEmpty, existing.map({ $0.identity == identity }) ?? true else { return nil }
        let name = CompanyNote.trimmed(existing?.companyName ?? companyName)
        let evidence = links.map { CompanyNote.SourceLink(id: $0.id, label: $0.label, url: $0.url) }
        var note = CompanyNote(id: existing?.id ?? UUID(), identity: identity, companyName: name.isEmpty ? identity.symbol : name,
                               thesis: CompanyNote.trimmed(thesis), evidence: evidence,
                               criteria: Self.lines(criteria), questions: Self.lines(questions),
                               createdAt: existing?.createdAt ?? now, editedAt: existing?.editedAt ?? now)
        if let existing {
            let changed = note.thesis != existing.thesis || note.evidence != existing.evidence
                || note.criteria != existing.criteria || note.questions != existing.questions
            if changed { note.editedAt = max(now, existing.editedAt) }
        }
        return note.valid ? note : nil
    }
}

// MARK: - Notebook file

struct CompanyNotebook: Codable, Equatable {
    static let currentVersion = 1
    static let limit = 500

    var version = currentVersion
    /// Sample notebooks and personal notebooks are separate files and never load into each other.
    var sample: Bool
    var notes: [CompanyNote] = []

    init(sample: Bool, notes: [CompanyNote] = []) {
        self.sample = sample
        self.notes = notes
    }

    private enum CodingKeys: String, CodingKey { case version, sample, notes }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        sample = try container.decode(Bool.self, forKey: .sample)
        notes = try container.decode([CompanyNote].self, forKey: .notes)
        guard version == Self.currentVersion, notes.count <= Self.limit, notes.allSatisfy(\.valid),
              Set(notes.map(\.id)).count == notes.count else {
            throw DecodingError.dataCorruptedError(forKey: .notes, in: container, debugDescription: "Unsupported or invalid notebook")
        }
    }

    private static func newestFirst(_ a: CompanyNote, _ b: CompanyNote) -> Bool {
        a.editedAt != b.editedAt ? a.editedAt > b.editedAt : a.id.uuidString < b.id.uuidString
    }

    /// Notes for this exact ticker and issuer.
    func notes(for identity: CompanyNoteIdentity) -> [CompanyNote] {
        notes.filter { $0.identity == identity }.sorted(by: Self.newestFirst)
    }

    /// Notes kept under another ticker of the same SEC issuer, such as another share class.
    func otherTickers(of identity: CompanyNoteIdentity) -> [CompanyNote] {
        notes.filter { $0.identity.sameIssuer(as: identity) && $0.identity.symbol != identity.symbol }.sorted(by: Self.newestFirst)
    }

    func search(_ query: String) -> [CompanyNote] { notes.filter { $0.matches(query) }.sorted(by: Self.newestFirst) }

    func note(_ id: UUID) -> CompanyNote? { notes.first { $0.id == id } }

    /// Inserts or replaces by id. A note never changes ticker or issuer after creation.
    mutating func put(_ note: CompanyNote) -> Bool {
        guard note.valid else { return false }
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            guard notes[index].identity == note.identity, notes[index].createdAt == note.createdAt else { return false }
            notes[index] = note
        } else {
            guard notes.count < Self.limit else { return false }
            notes.append(note)
        }
        return true
    }

    mutating func remove(_ id: UUID) { notes.removeAll { $0.id == id } }
}

// MARK: - Local store

/// Notes live only in the app's Application Support folder, beside (never inside) reading state
/// and saved Kea briefs. No network request reads or writes them.
@MainActor
final class CompanyNotebookStore: ObservableObject {
    enum Kind: String { case personal, sample
        var fileName: String { self == .sample ? "company-notebook-sample.json" : "company-notebook.json" }
    }

    static let personal = CompanyNotebookStore(kind: .personal)
    static let sample = CompanyNotebookStore(kind: .sample)
    static func shared(sample: Bool) -> CompanyNotebookStore { sample ? Self.sample : Self.personal }

    let kind: Kind
    @Published private(set) var notebook: CompanyNotebook
    @Published private(set) var warning: String?
    private var writesBlocked = false
    private let files: ResearchFileStore
    private let clock: () -> Date

    init(kind: Kind, files: ResearchFileStore = .standard, clock: @escaping () -> Date = Date.init) {
        self.kind = kind
        self.files = files
        self.clock = clock
        notebook = CompanyNotebook(sample: kind == .sample)
        switch files.load(CompanyNotebook.self, from: kind.fileName) {
        case .missing: break
        case .loaded(let stored) where stored.sample == (kind == .sample):
            notebook = stored
        case .loaded:
            // A file of the other kind is left untouched rather than mixed in or replaced.
            writesBlocked = true
            warning = "This notebook file belongs to a different notebook and was left unchanged. New notes can’t be saved until it’s removed."
        case .unreadable(let preserved):
            warning = preserved == nil
                ? "Saved notes couldn’t be opened and couldn’t be moved aside. New notes won’t be saved this session, so nothing is overwritten."
                : "Saved notes couldn’t be opened. A copy was kept on this device; new notes will be saved normally."
            writesBlocked = preserved == nil
        }
    }

    var isSample: Bool { kind == .sample }

    /// Saves a draft as a new or edited note. Returns the stored note, or nil when nothing was written.
    @discardableResult
    func save(_ draft: CompanyNoteDraft, identity: CompanyNoteIdentity, companyName: String, replacing id: UUID? = nil) -> CompanyNote? {
        let existing = id.flatMap(notebook.note)
        guard id == nil || existing != nil,
              let note = draft.note(identity: identity, companyName: companyName, replacing: existing, now: clock()) else { return nil }
        if note == existing { return note }
        var updated = notebook
        guard updated.put(note), persist(updated) else { return nil }
        return note
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard notebook.note(id) != nil else { return false }
        var updated = notebook
        updated.remove(id)
        return persist(updated)
    }

    /// For an explicit, user-confirmed local data reset only.
    func eraseAll() throws {
        try files.save(CompanyNotebook(sample: isSample), to: kind.fileName)
        notebook = CompanyNotebook(sample: isSample)
        writesBlocked = false
        warning = nil
    }

    private func persist(_ updated: CompanyNotebook) -> Bool {
        guard !writesBlocked else { return false }
        do {
            try files.save(updated, to: kind.fileName)
            notebook = updated
            if warning?.hasPrefix("Notes couldn’t be saved") == true { warning = nil }
            return true
        } catch {
            warning = "Notes couldn’t be saved on this device. Your earlier saved notes are unchanged."
            return false
        }
    }
}

#if os(iOS)
import SwiftUI

// MARK: - Entry points

/// Notes for one followable company. Route: company research → notes for `symbol`.
struct CompanyNotebookView: View {
    let symbol: String
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore

    var body: some View {
        let sample = store.mode == .demo
        let directory = sample || !owner.isConnected ? store.companies : owner.companies
        let company = directory.first { $0.symbol == symbol } ?? (sample ? nil : store.company(symbol))
        Group {
            if let company, let identity = CompanyNoteIdentity(company) {
                CompanyNotesPage(company: company, identity: identity, sample: sample, notebook: .shared(sample: sample))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Notes unavailable").font(.display(.title3)).foregroundStyle(Palette.ink)
                        Text("Notes are kept by exact ticker and SEC issuer number. \(symbol) has no issuer number in this directory, so a note can’t be attached safely.")
                            .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                    }.padding(20).frame(maxWidth: .infinity, alignment: .leading).readableWidth()
                }.canvasBackground().navigationTitle("Notes").navigationBarTitleDisplayMode(.inline)
            }
        }.id("\(sample)|\(symbol)")
    }
}

/// Every note in the current notebook, newest edit first, with search. Route: Saved → Notes.
struct CompanyNotebookIndexView: View {
    @EnvironmentObject private var store: ResearchStore

    var body: some View {
        let sample = store.mode == .demo
        NotebookIndex(sample: sample, notebook: .shared(sample: sample)).id(sample)
    }
}

// MARK: - Company page

/// The notes page for one company.
private struct CompanyNotesPage: View {
    let company: ResearchCompany
    let identity: CompanyNoteIdentity
    let sample: Bool
    @ObservedObject var notebook: CompanyNotebookStore
    @EnvironmentObject private var store: ResearchStore
    @State private var editing: NoteEditorTarget?

    var body: some View {
        let notes = notebook.notebook.notes(for: identity)
        let related = notebook.notebook.otherTickers(of: identity)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                NotebookStatus(notebook: notebook, sample: sample)
                Button("New note") { editing = .new(identity: identity, name: company.displayName) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(notebook.notebook.notes.count >= CompanyNotebook.limit)
                    .accessibilityIdentifier("notebook.new")
                if notes.isEmpty {
                    Text("No notes for \(identity.symbol) yet. Write down why you’re watching, the evidence you trust and what would change your mind.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Kicker(text: notes.count == 1 ? "1 note" : "\(notes.count) notes")
                        ForEach(notes) { note in
                            Hairline()
                            NavigationLink { NoteDetail(id: note.id, notebook: notebook, sample: sample) } label: { NoteRow(note: note, showsTicker: false) }
                                .buttonStyle(RowPressStyle())
                        }
                    }
                }
                if !related.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Kicker(text: "Same issuer, other tickers")
                        Text("These notes stay with the ticker they were written for.")
                            .font(.kea(.footnote)).foregroundStyle(Palette.muted).padding(.bottom, 6)
                        ForEach(related) { note in
                            Hairline()
                            NavigationLink { NoteDetail(id: note.id, notebook: notebook, sample: sample) } label: { NoteRow(note: note, showsTicker: true) }
                                .buttonStyle(RowPressStyle())
                        }
                    }
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading).readableWidth()
        }
        .canvasBackground()
        .navigationTitle("\(identity.symbol) notes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { target in NoteEditor(target: target, notebook: notebook) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TickerChip(symbol: identity.symbol, prominent: true)
                if store.isFollowing(identity.symbol) {
                    Text("Following").font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                }
            }
            Text(company.displayName).font(.display(.title2, weight: .bold)).foregroundStyle(Palette.ink)
            Text("SEC issuer \(identity.cik)").font(.mono(.caption)).foregroundStyle(Palette.muted)
                .accessibilityLabel("SEC issuer number \(identity.cik.map(String.init).joined(separator: " "))")
        }.accessibilityElement(children: .combine)
    }
}

// MARK: - Index

/// The notebook index: companies that have notes.
private struct NotebookIndex: View {
    let sample: Bool
    @ObservedObject var notebook: CompanyNotebookStore
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @AppStorage(PrivateWatchlistSelection.storageKey) private var watchlist = Data()
    @State private var query = ""
    @State private var editing: NoteEditorTarget?

    private struct Writable: Identifiable {
        let identity: CompanyNoteIdentity
        let name: String
        var id: String { identity.symbol }
    }

    /// Followed companies with a known issuer number; unknown tickers can't take a note.
    private var writable: [Writable] {
        let source = !sample && owner.isConnected
            ? PrivateWatchlistSelection.load(watchlist, defaults: owner.priorityCompanies).resolved(in: owner.companies)
            : store.followedCompanies
        return source.compactMap { company in CompanyNoteIdentity(company).map { Writable(identity: $0, name: company.displayName) } }
    }

    var body: some View {
        let results = notebook.notebook.search(query)
        List {
            Section {
                NotebookStatus(notebook: notebook, sample: sample)
                if !writable.isEmpty, notebook.notebook.notes.count < CompanyNotebook.limit {
                    Menu {
                        ForEach(writable) { item in
                            Button("\(item.identity.symbol) · \(item.name)") { editing = .new(identity: item.identity, name: item.name) }
                        }
                    } label: {
                        Label("New note for a followed company", systemImage: "square.and.pencil").font(.kea(.subheadline, weight: .semibold))
                    }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("notebook.index.new")
                }
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            Section {
                if notebook.notebook.notes.isEmpty {
                    Text("No notes yet. Open a company you follow to write a thesis, evidence and open questions.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                } else if results.isEmpty {
                    Text("No notes match “\(query)”.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                }
                ForEach(results) { note in
                    NavigationLink { NoteDetail(id: note.id, notebook: notebook, sample: sample) } label: { NoteRow(note: note, showsTicker: true) }
                }
            } header: {
                if !notebook.notebook.notes.isEmpty {
                    Kicker(text: query.isEmpty ? "Newest edit first · \(results.count)" : "Matches · \(results.count)")
                }
            }
            .listRowBackground(Color.clear).listRowSeparatorTint(Palette.hairline)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .canvasBackground()
        .searchable(text: $query, prompt: "Ticker, company or words in a note")
        .navigationTitle(sample ? "Sample notes" : "Notes")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { target in NoteEditor(target: target, notebook: notebook) }
    }
}

private struct NotebookStatus: View {
    @ObservedObject var notebook: CompanyNotebookStore
    let sample: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if sample { SampleBanner(text: "Sample notebook. Notes written in sample mode stay here and never appear with your own notes.") }
            if let warning = notebook.warning {
                NoticeView(text: warning, symbol: "externaldrive.badge.exclamationmark", tone: .caution)
            }
            Text("Your notes stay on this device and are never sent anywhere. They’re kept apart from Kea briefs.")
                .font(.kea(.footnote)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct NoteRow: View {
    let note: CompanyNote
    let showsTicker: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showsTicker {
                HStack(spacing: 6) {
                    TickerChip(symbol: note.identity.symbol)
                    Text(note.companyName).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                }
            }
            Text(note.thesis).font(.kea(.body)).foregroundStyle(Palette.ink).lineLimit(3).multilineTextAlignment(.leading)
            metaLine(["Edited \(note.editedAt.formatted(date: .abbreviated, time: .shortened))",
                      note.evidence.count == 1 ? "1 source" : "\(note.evidence.count) sources"])
                .font(.kea(.caption)).foregroundStyle(Palette.muted)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

/// One note: thesis, criteria, questions and evidence links.
private struct NoteDetail: View {
    let id: UUID
    @ObservedObject var notebook: CompanyNotebookStore
    let sample: Bool
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: ResearchStore
    @EnvironmentObject private var owner: OwnerResearchStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: NoteEditorTarget?
    @State private var confirmingRemoval = false

    var body: some View {
        Group {
            if let note = notebook.notebook.note(id) { content(note) }
            else {
                Text("This note was removed.").font(.kea(.subheadline)).foregroundStyle(Palette.muted)
                    .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .canvasBackground()
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { target in NoteEditor(target: target, notebook: notebook) }
        .confirmationDialog("Delete this note?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
            Button("Delete note", role: .destructive) { if notebook.remove(id) { dismiss() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("It’s removed from this device. This can’t be undone.") }
    }

    private func content(_ note: CompanyNote) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if sample { SampleBanner(text: "A note in the sample notebook.") }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TickerChip(symbol: note.identity.symbol, prominent: true)
                        Text("Your note · not a Kea brief").font(.kea(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                    Text(note.companyName).font(.display(.title3, weight: .bold)).foregroundStyle(Palette.ink)
                    Text("SEC issuer \(note.identity.cik)").font(.mono(.caption)).foregroundStyle(Palette.muted)
                    Text("Edited \(note.editedAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.kea(.footnote, weight: .semibold)).foregroundStyle(Palette.ink).accessibilityIdentifier("notebook.editedAt")
                    if note.editedAt != note.createdAt {
                        Text("Created \(note.createdAt.formatted(date: .abbreviated, time: .shortened))").font(.kea(.caption)).foregroundStyle(Palette.muted)
                    }
                }
                section("Thesis") { Text(note.thesis).font(.kea(.body)).foregroundStyle(Palette.ink).textSelection(.enabled) }
                section("Evidence") {
                    if note.evidence.isEmpty { empty("No sources linked yet.") }
                    ForEach(note.evidence) { link in SourceLinkRow(link: link) }
                }
                section("Decision criteria") { bullets(note.criteria, empty: "No criteria yet.") }
                section("Open questions") { bullets(note.questions, empty: "No open questions.") }
                HStack(spacing: 12) {
                    Button("Edit note") { editing = .edit(note) }.buttonStyle(SecondaryButtonStyle()).accessibilityIdentifier("notebook.edit")
                    Button("Delete", role: .destructive) { confirmingRemoval = true }.font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                }
                if let company = registeredCompany(note.identity) {
                    Button("Open \(company.symbol) research") {
                        router.push(.companySection(symbol: company.symbol, section: .research))
                    }
                    .font(.kea(.subheadline, weight: .semibold)).frame(minHeight: 44)
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading).readableWidth()
        }
    }

    private func registeredCompany(_ identity: CompanyNoteIdentity) -> ResearchCompany? {
        let connected = sample || !owner.isConnected ? nil : owner.companies.first { $0.symbol == identity.symbol }
        let company = connected ?? store.company(identity.symbol)
        guard let company, CompanyNoteIdentity(company) == identity else { return nil }
        return company
    }

    private func section<Body: View>(_ title: String, @ViewBuilder _ body: () -> Body) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.kea(.headline)).foregroundStyle(Palette.ink).accessibilityAddTraits(.isHeader)
            body()
        }
    }

    private func empty(_ text: String) -> some View { Text(text).font(.kea(.subheadline)).foregroundStyle(Palette.muted) }

    @ViewBuilder private func bullets(_ lines: [String], empty text: String) -> some View {
        if lines.isEmpty { empty(text) }
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("•").foregroundStyle(Palette.muted).accessibilityHidden(true)
                Text(line).font(.kea(.body)).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Shows the full original address, not only a title, before the user opens it in the browser.
private struct SourceLinkRow: View {
    let link: CompanyNote.SourceLink

    var body: some View {
        if let url = URL(string: link.url) {
            Link(destination: url) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(link.label.isEmpty ? (URLComponents(string: link.url)?.host ?? link.url) : link.label)
                        .font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.focus).multilineTextAlignment(.leading)
                    Text(link.url).font(.mono(.caption2)).foregroundStyle(Palette.muted).multilineTextAlignment(.leading)
                        .lineLimit(3).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .accessibilityHint("Opens the original source in your browser")
        }
    }
}

// MARK: - Editor

private enum NoteEditorTarget: Identifiable {
    case new(identity: CompanyNoteIdentity, name: String)
    case edit(CompanyNote)

    var id: String {
        switch self {
        case .new(let identity, _): return "new|\(identity.symbol)|\(identity.cik)"
        case .edit(let note): return note.id.uuidString
        }
    }
}

/// Create or edit a note. Length and count limits are enforced before saving.
private struct NoteEditor: View {
    let target: NoteEditorTarget
    @ObservedObject var notebook: CompanyNotebookStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = CompanyNoteDraft()
    @State private var loaded = false
    @State private var saveFailed = false

    private var identity: CompanyNoteIdentity {
        switch target { case .new(let identity, _): return identity; case .edit(let note): return note.identity }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("What do you believe, and why?", text: $draft.thesis, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("notebook.thesis")
                } header: { Text("Thesis") } footer: {
                    Text("\(CompanyNote.trimmed(draft.thesis).count) of \(CompanyNote.thesisLimit) characters").monospacedDigit()
                }
                Section {
                    ForEach($draft.evidence) { $link in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Source name (optional)", text: $link.label)
                            TextField("https://", text: $link.url)
                                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .font(.mono(.footnote))
                                .accessibilityIdentifier("notebook.link.url")
                            if let message = draft.problem(for: link)?.message {
                                Text(message).font(.kea(.caption)).foregroundStyle(Palette.caution)
                            }
                        }
                    }.onDelete { draft.evidence.remove(atOffsets: $0) }
                    if draft.evidence.count < CompanyNote.linkLimit {
                        Button("Add evidence link") { draft.evidence.append(.init()) }
                    }
                } header: { Text("Evidence") } footer: {
                    Text("Link the original filing, release or article. The address is kept exactly as entered.")
                }
                LineSection(title: "Decision criteria", placeholder: "What would make you act or change your mind?", lines: $draft.criteria)
                LineSection(title: "Open questions", placeholder: "What do you still need to find out?", lines: $draft.questions)
                let problems = draft.problems.filter { if case .link = $0 { return false }; return $0 != .emptyThesis }
                if !problems.isEmpty || saveFailed {
                    Section {
                        ForEach(problems.map(\.message), id: \.self) { Text($0).foregroundStyle(Palette.caution) }
                        if saveFailed { Text(notebook.warning ?? "This note couldn’t be saved.").foregroundStyle(Palette.caution) }
                    }.font(.kea(.footnote))
                }
            }
            .navigationTitle(isNew ? "New \(identity.symbol) note" : "Edit \(identity.symbol) note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(!draft.problems.isEmpty).accessibilityIdentifier("notebook.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if case .edit(let note) = target { draft = CompanyNoteDraft(note) }
            }
        }
    }

    private var isNew: Bool { if case .new = target { return true }; return false }

    private func save() {
        let result: CompanyNote?
        switch target {
        case .new(let identity, let name): result = notebook.save(draft, identity: identity, companyName: name)
        case .edit(let note): result = notebook.save(draft, identity: note.identity, companyName: note.companyName, replacing: note.id)
        }
        if result != nil { dismiss() } else { saveFailed = true }
    }
}

private struct LineSection: View {
    let title: String
    let placeholder: String
    @Binding var lines: [String]

    var body: some View {
        Section(title) {
            ForEach(lines.indices, id: \.self) { index in
                TextField(placeholder, text: Binding(get: { index < lines.count ? lines[index] : "" },
                                                     set: { if index < lines.count { lines[index] = $0 } }), axis: .vertical)
            }.onDelete { lines.remove(atOffsets: $0) }
            if lines.count < CompanyNote.listLimit {
                Button("Add \(title == "Open questions" ? "question" : "criterion")") { lines.append("") }
            }
        }
    }
}
#endif
