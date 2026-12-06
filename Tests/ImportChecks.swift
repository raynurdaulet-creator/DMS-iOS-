import Foundation
import CryptoKit

// Run on macOS using the command in README.md. An optional ZIP checks a private export locally.
@main
enum ImportChecks {
    @MainActor static func main() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dataDir = temp.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let suite = "dms.import-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: temp) }
        let original = Data([0xEF, 0xBB, 0xBF]) + Data(#"""
        {"future":{"keep":true},"exportedAt":"2026-12-01T00:00:00Z","attachments":[],"state":{"settings":{"currency":"KZT","timezone":"UTC"},"cars":[],"renters":[{"id":"demo","name":"Пример","notes":"заметка","future":["x",2]}],"rentals":[],"transactions":[],"services":[],"dayRules":[],"reminders":[],"extra":{"anotherField":false}}}
        """#.utf8)
        let json = dataDir.appendingPathComponent("autopark-sample.json")
        try original.write(to: json)
        let digest = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
        let record: [String: Any] = ["path":"data/autopark-sample.json", "bytes":original.count, "sha256":digest]
        let manifest = temp.appendingPathComponent("manifest.json")
        try JSONSerialization.data(withJSONObject: ["files":[record]]).write(to: manifest)

        func zip(_ name: String, level: String, files: [String]) throws -> URL {
            let output = temp.appendingPathComponent(name + ".zip")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.currentDirectoryURL = temp
            proc.arguments = ["-q", level, output.path] + files
            try proc.run()
            proc.waitUntilExit()
            precondition(proc.terminationStatus == 0)
            return output
        }
        for level in ["-0","-9"] {
            let url = try zip("test" + level, level: level, files: ["data/autopark-sample.json","manifest.json"])
            let model = try FleetIO.loadFile(url)
            precondition(model.originalJSON == original)
            precondition(model.state.renters?.first?.notes == "заметка")
        }
        let packed = temp.appendingPathComponent("test-9.zip")
        let caseURL = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath: $0) } ?? packed
        let input = try FleetIO.loadFile(caseURL)
        let cache = temp.appendingPathComponent("state.json")
        let store = FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil)
        await store.restore()
        await store.importFile(caseURL)
        precondition(store.problem == nil && store.source == .file && store.saved?.snapshot.originalJSON == input.originalJSON)
        let first = try JSONDecoder().decode(SavedFleet.self, from: Data(contentsOf: cache))
        precondition(first.snapshot.originalJSON == input.originalJSON)

        try Data("{}".utf8).write(to: temp.appendingPathComponent("invalid.json"))
        await store.importFile(temp.appendingPathComponent("invalid.json"))
        precondition(store.problem != nil && store.saved?.snapshot.originalJSON == input.originalJSON)
        let restored = FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil)
        await restored.restore()
        precondition(restored.source == .file && restored.saved?.snapshot.originalJSON == input.originalJSON)

        let seedCache = temp.appendingPathComponent("seed-cache.json")
        let seeded = FleetStore(defaults: defaults, cacheURL: seedCache, initialDocument: json)
        await seeded.restore()
        precondition(seeded.source == .file && seeded.saved?.snapshot.originalJSON == original)
        try FileManager.default.removeItem(at: json)
        let again = FleetStore(defaults: defaults, cacheURL: seedCache, initialDocument: nil)
        await again.restore()
        precondition(again.source == .file && again.saved?.snapshot.originalJSON == original)

        try original.write(to: json)
        var wrong = record
        wrong["sha256"] = String(repeating: "0", count: 64)
        try JSONSerialization.data(withJSONObject: ["files":[wrong]]).write(to: manifest)
        let bad = try zip("bad-hash", level: "-9", files: ["data/autopark-sample.json","manifest.json"])
        precondition((try? FleetIO.loadFile(bad)) == nil)
        try original.write(to: dataDir.appendingPathComponent("autopark-second.json"))
        let ambiguous = try zip("two", level: "-9", files: ["data/autopark-second.json","data/autopark-sample.json"])
        precondition((try? FleetIO.loadFile(ambiguous)) == nil)
        print("ZIP import, full byte-for-byte preservation, first launch, restart and failure recovery passed.")
    }
}
