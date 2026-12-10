//
//  MacroCalendar.swift
//  Kea
//
//  The U.S. macro calendar on the Updates page: jobs and CPI release dates (BLS) and FOMC decisions and
//  meetings (Federal Reserve). `MacroRelease` holds a hard-coded schedule last checked on `checkedDay`;
//  nothing is fetched, so the list must be updated by hand when the agencies publish new dates.
//  `MacroCalendarView` lists what is still upcoming.
//  Design: docs/design/monitoring-and-alerts.md
//  Design: docs/ui/today-and-updates.md
//

import Foundation

/// A dated extract from the published Federal Reserve and BLS release schedules.
struct MacroRelease: Identifiable {
    enum Kind: String, CaseIterable, Identifiable {
        case employment
        case inflation
        case fedDecision
        case fedPressConference
        case fedPolicyMeeting
        case fedStrategyMeeting

        var id: Self { self }

        var title: String {
            switch self {
            case .employment: "U.S. jobs report"
            case .inflation: "U.S. consumer prices"
            case .fedDecision: "Fed rate decision"
            case .fedPressConference: "Fed press conference"
            case .fedPolicyMeeting: "Fed policy meeting"
            case .fedStrategyMeeting: "Fed strategy meeting"
            }
        }

        var publisher: String {
            switch self {
            case .employment, .inflation: "Bureau of Labor Statistics"
            case .fedDecision, .fedPressConference, .fedPolicyMeeting, .fedStrategyMeeting: "Federal Reserve"
            }
        }

        var source: URL? {
            let address: String
            switch self {
            case .employment: address = "https://www.bls.gov/schedule/news_release/empsit.htm"
            case .inflation: address = "https://www.bls.gov/schedule/news_release/cpi.htm"
            case .fedDecision, .fedPressConference: address = "https://www.federalreserve.gov/newsevents/2026-december.htm"
            case .fedPolicyMeeting, .fedStrategyMeeting: address = "https://www.federalreserve.gov/newsevents/pressreleases/monetary20261112a.htm"
            }
            return URL(string: address)
        }
    }

    let kind: Kind
    let date: Date
    let referenceMonth: String
    var tentativeEnd: Date? = nil
    var id: String { "\(kind.rawValue)|\(referenceMonth)" }

    /// The day the schedule below was last compared with the agencies' published calendars.
    static let checkedDay = "2026-11-24"
    private static let releases: [Self] = {
        let inflation = ["2026-12-10", "2027-01-13", "2027-02-11", "2027-03-10", "2027-04-13", "2027-05-12",
                         "2027-06-10", "2027-07-14", "2027-08-11", "2027-09-14", "2027-10-14", "2027-11-10", "2027-12-10"]
        let jobs = ["2026-12-04", "2027-01-08", "2027-02-05", "2027-03-05", "2027-04-02", "2027-05-07",
                    "2027-06-04", "2027-07-02", "2027-08-06", "2027-09-03", "2027-10-08", "2027-11-05", "2027-12-03"]
        let jobsReleases = jobs.compactMap { published(.employment, day: $0, hour: 8, minute: 30, priorMonth: true) }
        let pricesReleases = inflation.compactMap { published(.inflation, day: $0, hour: 8, minute: 30, priorMonth: true) }
        let fedReleases = [published(.fedDecision, day: "2026-12-09", hour: 14, minute: 0, priorMonth: false),
                           published(.fedPressConference, day: "2026-12-09", hour: 14, minute: 30, priorMonth: false)]
            .compactMap { $0 }
        let decisions = [("2027-01-26", "2027-01-27"), ("2027-03-16", "2027-03-17"), ("2027-04-27", "2027-04-28"),
                         ("2027-06-08", "2027-06-09"), ("2027-07-27", "2027-07-28"), ("2027-09-14", "2027-09-15"),
                         ("2027-11-16", "2027-11-17"), ("2028-01-25", "2028-01-26")]
        let meetings = decisions.compactMap { tentative(.fedPolicyMeeting, first: $0.0, last: $0.1) }
        let strategy = tentative(.fedStrategyMeeting, first: "2027-10-26", last: "2027-10-27")
        return (jobsReleases + pricesReleases + fedReleases + meetings + [strategy].compactMap { $0 }).sorted { $0.date < $1.date }
    }()

    /// Releases still ahead of `now`; tentative multi-day meetings stay listed until their last day ends.
    static func upcoming(from now: Date) -> [Self] {
        releases.filter { ($0.tentativeEnd ?? $0.date) >= now }
    }

    private static func tentative(_ kind: Kind, first: String, last: String) -> Self? {
        guard var release = published(kind, day: first, hour: 0, minute: 0, priorMonth: false),
              let end = published(kind, day: last, hour: 23, minute: 59, priorMonth: false) else { return nil }
        release.tentativeEnd = end.date
        return release
    }

    /// Builds a release at an Eastern-time clock time. `priorMonth` labels BLS releases with the month
    /// they measure (the month before publication). Invalid calendar days return nil.
    private static func published(_ kind: Kind, day: String, hour: Int, minute: Int, priorMonth: Bool) -> Self? {
        guard let eastern = TimeZone(identifier: "America/New_York") else { return nil }
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = eastern
        let dateParts = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute)
        guard let date = calendar.date(from: dateParts),
              calendar.component(.day, from: date) == parts[2],
              let reference = calendar.date(byAdding: .month, value: priorMonth ? -1 : 0, to: date) else { return nil }
        let components = calendar.dateComponents([.year, .month], from: reference)
        guard let year = components.year, let month = components.month else { return nil }
        return Self(kind: kind, date: date, referenceMonth: String(format: "%04d-%02d", year, month))
    }
}

#if os(iOS)
import SwiftUI

/// Shows the next eight upcoming releases (all on request) with their publisher and source link.
struct MacroCalendarView: View {
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var scenePhase
    @State private var now = Date()
    @State private var allDates = false

    var body: some View {
        let upcoming = MacroRelease.upcoming(from: now)
        let next = allDates ? upcoming[...] : upcoming.prefix(8)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Calendar checked \(ResearchDate.display(MacroRelease.checkedDay))")
                    .font(.mono(.caption, weight: .medium)).foregroundStyle(Palette.muted)
                if let lead = next.first {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(lead.tentativeEnd != nil ? "Next event" : lead.date.formatted(.dateTime.month(.abbreviated).day()))
                            .font(.display(.largeTitle, weight: .light)).monospacedDigit()
                        event(lead)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(18).keaFluidField()
                    ForEach(next.dropFirst()) { release in
                        event(release)
                        Hairline()
                    }
                    if !allDates && upcoming.count > next.count {
                        Button("Show all published dates") { allDates = true }.buttonStyle(SecondaryButtonStyle())
                    }
                } else {
                    SectionHeader(title: "No future dates in this snapshot", detail: "Open the publishers’ calendars to check the latest schedule.")
                    ForEach([MacroRelease.Kind.employment, .inflation, .fedPolicyMeeting]) { kind in
                        if let source = kind.source {
                            SafariLinkButton(title: kind.title, url: source, prominent: false)
                        }
                    }
                }
            }.padding(20).readableWidth()
        }
        .overviewBackground()
        .navigationTitle("U.S. macro calendar").navigationBarTitleDisplayMode(.inline)
        .onChange(of: scenePhase) { _, phase in if phase == .active { now = Date() } }
    }

    private func event(_ release: MacroRelease) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(release.kind.title).font(.kea(.headline))
            if let end = release.tentativeEnd {
                Text(meetingDays(from: release.date, through: end))
                    .font(.kea(.subheadline)).monospacedDigit()
                Text("Tentative · Eastern Time").font(.kea(.caption)).foregroundStyle(Palette.muted)
            } else {
                Text(release.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year().hour().minute().timeZone(.specificName(.short)).locale(locale)))
                    .font(.kea(.subheadline)).monospacedDigit()
                if let month = ResearchDate.parse(release.referenceMonth + "-15") {
                    Text(month.formatted(.dateTime.month(.wide).year().locale(locale)))
                        .font(.kea(.caption)).foregroundStyle(Palette.muted)
                }
            }
            if let source = release.kind.source {
                SafariLinkButton(title: release.kind.publisher, url: source, prominent: false)
                    .accessibilityIdentifier("macro.source.\(release.kind.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macro.event.\(release.id)")
    }

    private func meetingDays(from: Date, through: Date) -> String {
        let format = DateIntervalFormatter()
        format.locale = locale
        format.timeZone = TimeZone(identifier: "America/New_York")
        format.dateStyle = .medium
        format.timeStyle = .none
        return format.string(from: from, to: through)
    }
}
#endif
