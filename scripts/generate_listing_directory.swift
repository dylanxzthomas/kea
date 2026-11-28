import Foundation

@main enum GenerateListingDirectory {
    static func main() throws {
        let directory = URL(filePath: "App/IncludedFinancials", directoryHint: .isDirectory)
        func archive(_ name: String) throws -> Data {
            try Data(contentsOf: directory.appendingPathComponent(name + ".json"))
        }
        let index = try IncludedArchiveDirectory.derive(screens: archive(IncludedArchiveDirectory.screens),
                                                        histories: archive(IncludedArchiveDirectory.histories))
        guard index.latestScreen != nil, !index.listings.isEmpty, !index.historyListings.isEmpty else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(index) + Data([0x0A])
        try bytes.write(to: directory.appendingPathComponent(IncludedArchiveDirectory.resource + ".json"), options: .atomic)
        print("Indexed \(index.listings.count) exact listings and \(index.historyListings.count) histories.")
    }
}
