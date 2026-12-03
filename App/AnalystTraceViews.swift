import SwiftUI

/// analyst-trace-v1: everything that went into one call, for the owner as developer.
/// Every field is optional; older runs carry less.
struct AnalystTrace: Decodable, Equatable {
    struct Step: Decodable, Equatable, Identifiable {
        let name: String
        let model: String?
        let seconds: Double?
        let costUsd: Double?
        let detail: String?
        var id: String { name + (model ?? "") }
    }
    struct Driver: Decodable, Equatable, Identifiable {
        let name: String
        let measure: String?
        let historyTest: String?
        let verdict: String?
        var id: String { name }
    }
    struct Role: Decodable, Equatable, Identifiable {
        let role: String
        let summary: String?
        let label: String?
        let impliedReturn: Double?
        let text: String?
        var id: String { role }
    }
    struct Run: Decodable, Equatable, Identifiable {
        let run: String
        let impliedReturn: Double?
        let conviction: String?
        let roles: [Role]?
        var id: String { run }
    }
    struct Case: Decodable, Equatable, Identifiable {
        let name: String
        let weight: Double?
        let earningsGrowth: Double?
        let returnOnNewInvestment: Double?
        let advantageYears: Double?
        let impliedReturn: Double?
        var id: String { name }
    }
    struct Check: Decodable, Equatable, Identifiable {
        let check: String
        let passed: Bool?
        var id: String { check }
    }
    struct Calculation: Decodable, Equatable {
        let cases: [Case]?
        let weightedImpliedReturn: Double?
        let requiredReturn: Double?
        let gap: Double?
        let rank: Int?
        let rankedAmong: Int?
        let label: String?
        let conviction: String?
        let convictionChecks: [Check]?
    }
    struct Dropped: Decodable, Equatable, Identifiable {
        let what: String
        let why: String?
        var id: String { what + (why ?? "") }
    }
    struct Checks: Decodable, Equatable {
        let quotesChecked: Int?
        let figuresChecked: Int?
        let citations: Int?
        let dropped: [Dropped]?
    }
    struct News: Decodable, Equatable {
        let searches: Int?
        let pagesRead: Int?
        let claims: Int?
        let events: Int?
        let corroborated: Int?
    }

    let ticker: String
    let company: String?
    let writtenOn: String?
    let costUsd: Double?
    let seconds: Double?
    let steps: [Step]?
    let drivers: [Driver]?
    let runs: [Run]?
    let calculation: Calculation?
    let checks: Checks?
    let news: News?
}

/// How a call was built, step by step: what was read, what it cost, what each role said, the
/// arithmetic from cases to rating, and every check. Plain, dense and complete on purpose.
struct AnalystTraceView: View {
    @EnvironmentObject private var analyst: AnalystDeskStore
    let ticker: String
    @State private var trace: AnalystTrace?
    @State private var failed = false
    @State private var openRole: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("How this call was built").font(.display(size: 30, weight: .light)).foregroundStyle(Palette.ink)
                if let trace { content(trace) }
                else if failed {
                    Text("No trace is stored for \(ticker) yet. Traces are kept for analyses run after the trace update.")
                        .font(.kea(.subheadline)).foregroundStyle(Palette.muted).surface()
                } else {
                    ProgressView().tint(AnalystStyle.ice)
                }
            }
            .padding(18)
            .readableWidth()
        }
        .canvasBackground()
        .navigationBarTitleDisplayMode(.inline)
        .task(id: ticker) {
            trace = await analyst.trace(ticker)
            failed = trace == nil
        }
    }

    @ViewBuilder private func content(_ trace: AnalystTrace) -> some View {
        HStack(spacing: 0) {
            stat(trace.costUsd.map { String(format: "$%.2f", $0) } ?? "—", "model cost")
            stat(trace.seconds.map { "\(Int($0 / 60))m \(Int($0) % 60)s" } ?? "—", "wall time")
            stat(trace.runs.map { "\($0.count)" } ?? "—", "independent runs")
        }
        .padding(.vertical, 14)
        .keaFluidField(cornerRadius: 18)

        if let steps = trace.steps, !steps.isEmpty {
            section("Pipeline") {
                ForEach(steps) { step in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            if let detail = step.detail { Text(detail).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
                        }
                        Spacer(minLength: 8)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(step.costUsd.map { String(format: "$%.3f", $0) } ?? "").font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.ink)
                            Text([step.model, step.seconds.map { String(format: "%.0fs", $0) }].compactMap { $0 }.joined(separator: " · "))
                                .font(.mono(.caption2)).foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
        }

        if let news = trace.news {
            section("News evidence") {
                HStack(spacing: 0) {
                    stat(news.searches.map(String.init) ?? "—", "searches", dark: false)
                    stat(news.pagesRead.map(String.init) ?? "—", "pages read", dark: false)
                    stat(news.events.map(String.init) ?? "—", "events", dark: false)
                    stat(news.corroborated.map(String.init) ?? "—", "corroborated", dark: false)
                }
            }
        }

        if let drivers = trace.drivers, !drivers.isEmpty {
            section("Driver history test") {
                ForEach(drivers) { driver in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(driver.name).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                            Spacer()
                            if let verdict = driver.verdict { Text(verdict).font(.mono(.caption2, weight: .semibold)).foregroundStyle(Palette.muted) }
                        }
                        if let test = driver.historyTest { Text(test).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Hairline() }
                }
            }
        }

        if let runs = trace.runs, !runs.isEmpty {
            section("Runs and roles") {
                ForEach(runs) { run in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Run \(run.run.uppercased())").font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
                            Spacer()
                            Text([run.impliedReturn.map { AnalystMemoFormat.percent($0, decimals: 2) }, run.conviction].compactMap { $0 }.joined(separator: " · "))
                                .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.ink)
                        }
                        ForEach(run.roles ?? []) { role in
                            let key = run.run + role.role
                            VStack(alignment: .leading, spacing: 6) {
                                Button { withAnimation(Motion.disclose) { openRole = openRole == key ? nil : key } } label: {
                                    HStack {
                                        if let persona = KeaPersona.from(role: role.role) { KeaPersonaAvatar(persona: persona, size: 28) }
                                        Text(role.role.capitalized).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                                        if let label = role.label { Text(label).font(.kea(.caption, weight: .semibold)).foregroundStyle(KeaSignal.rating(label)) }
                                        Spacer()
                                        if let implied = role.impliedReturn { Text(AnalystMemoFormat.percent(implied, decimals: 2)).font(.mono(.caption)).foregroundStyle(Palette.muted) }
                                        Image(systemName: openRole == key ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(Palette.faint)
                                    }
                                }
                                .buttonStyle(.plain)
                                if let summary = role.summary { Text(summary).font(.kea(.caption)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true) }
                                if openRole == key, let text = role.text {
                                    ScrollView(.horizontal) {
                                        Text(text).font(.system(size: 11, design: .default).monospacedDigit()).foregroundStyle(Palette.ink)
                                            .textSelection(.enabled).padding(10)
                                    }
                                    .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            .padding(10)
                            .background(Palette.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }

        if let calc = trace.calculation {
            section("From cases to rating") {
                ForEach(calc.cases ?? []) { item in
                    HStack {
                        Text(item.name.capitalized).font(.kea(.subheadline, weight: .semibold)).foregroundStyle(Palette.ink)
                        Spacer()
                        Text([item.weight.map { "w \(AnalystMemoFormat.percent($0))" },
                              item.earningsGrowth.map { "g \(AnalystMemoFormat.percent($0, decimals: 1))" },
                              item.returnOnNewInvestment.map { "roi \(AnalystMemoFormat.percent($0))" },
                              item.advantageYears.map { String(format: "%.0fy", $0) },
                              item.impliedReturn.map { "→ \(AnalystMemoFormat.percent($0, decimals: 2))" }].compactMap { $0 }.joined(separator: "  "))
                            .font(.mono(.caption)).foregroundStyle(Palette.muted)
                    }
                    .padding(.vertical, 6)
                    .overlay(alignment: .bottom) { Hairline() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    line("Weighted implied return", calc.weightedImpliedReturn.map { AnalystMemoFormat.percent($0, decimals: 2) })
                    line("Required return", calc.requiredReturn.map { AnalystMemoFormat.percent($0, decimals: 2) })
                    line("Gap", calc.gap.map { AnalystMemoFormat.signedPercent($0) })
                    line("Rank", calc.rank.map { r in calc.rankedAmong.map { "\(r) of \($0)" } ?? "\(r)" })
                    line("Rating", calc.label)
                    line("Conviction", calc.conviction)
                }
                .padding(.top, 8)
                ForEach(calc.convictionChecks ?? []) { check in
                    Label(check.check, systemImage: check.passed == true ? "checkmark.circle.fill" : "xmark.circle")
                        .font(.kea(.caption)).foregroundStyle(check.passed == true ? KeaSignal.strongBuy : KeaSignal.avoid)
                }
            }
        }

        if let checks = trace.checks {
            section("Checks") {
                line("Quotes found word for word", checks.quotesChecked.map(String.init))
                line("Figures matched to evidence", checks.figuresChecked.map(String.init))
                line("Citations", checks.citations.map(String.init))
                ForEach(checks.dropped ?? []) { drop in
                    Text("Dropped: \(drop.what)\(drop.why.map { " — \($0)" } ?? "")").font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.mono(.caption, weight: .semibold)).foregroundStyle(Palette.muted)
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func line(_ title: String, _ value: String?) -> some View {
        HStack {
            Text(title).font(.kea(.subheadline)).foregroundStyle(Palette.muted)
            Spacer()
            Text(value ?? "—").font(.mono(.subheadline, weight: .medium)).foregroundStyle(Palette.ink)
        }
    }

    private func stat(_ value: String, _ caption: String, dark: Bool = true) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.display(size: 22, weight: .light)).foregroundStyle(dark ? KeaBrand.ice : Palette.ink)
            Text(caption).font(.kea(.caption2)).foregroundStyle(dark ? KeaBrand.welcomeMuted : Palette.muted)
        }
        .frame(maxWidth: .infinity)
    }
}
