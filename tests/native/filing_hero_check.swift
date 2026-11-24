
/// Authored checks for the featured change's focal figure and monitor status line (CLAUDE-107).
@main enum FilingHeroCheck {
    static func main() {
        typealias K = FilingHero.Kind
        precondition(FilingHero.kind(monthly: true, briefComparison: true, reportedFigure: true, releaseRevenue: true) == K.monthlyRevenue)
        precondition(FilingHero.kind(monthly: false, briefComparison: true, reportedFigure: false, releaseRevenue: true) == K.briefComparison)
        precondition(FilingHero.kind(monthly: false, briefComparison: false, reportedFigure: true, releaseRevenue: true) == K.reportedFigure)
        precondition(FilingHero.kind(monthly: false, briefComparison: false, reportedFigure: false, releaseRevenue: true) == K.releaseRevenue)
        precondition(FilingHero.kind(monthly: false, briefComparison: false, reportedFigure: false, releaseRevenue: false) == K.none)

        let alphabet = "sec:0001652044:0001652044-26-000084"
        let nvidia = "sec:0001045810:0001045810-26-000088"
        precondition(FilingHero.includes(eventID: alphabet, issuers: ["0001652044"]))
        precondition(!FilingHero.includes(eventID: nvidia, issuers: ["0001652044"]))
        precondition(!FilingHero.includes(eventID: alphabet, issuers: []))
        precondition(FilingHero.includes(eventID: nvidia, issuers: nil))
        precondition(!FilingHero.includes(eventID: "sec:00016520440:fake", issuers: ["0001652044"]))
        precondition(!FilingHero.includes(eventID: "other:0001652044:fake", issuers: ["0001652044"]))

        precondition(FilingHero.statusLine(.quiet, lastChecked: "Nov 24, 9:00 AM CST")
                     == "No new filings in the last SEC check · SEC filings last checked Nov 24, 9:00 AM CST")
        precondition(FilingHero.statusLine(.quiet, lastChecked: nil) == "No new filings in the last SEC check")
        precondition(FilingHero.statusLine(.other, lastChecked: "Nov 24") == "SEC filings last checked Nov 24")
        precondition(FilingHero.statusLine(.other, lastChecked: nil) == nil)
        precondition(FilingHero.statusLine(.noCompanies, lastChecked: nil) == "No companies are set up for automatic filing checks")
        precondition(FilingHero.statusLine(.building, lastChecked: nil) == "The filing monitor is building or refreshing company coverage")
        precondition(FilingHero.statusLine(.noFilings, lastChecked: nil) == "No filings are available in Updates yet")
        print("Filing hero checks passed; authored values, no network.")
    }
}
