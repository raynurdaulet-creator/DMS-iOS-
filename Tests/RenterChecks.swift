import Foundation
import CoreGraphics

@main
enum RenterChecks {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? fm.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let cache = root.appendingPathComponent("snapshot.json")
        func open() async -> FleetStore {
            let store = FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil)
            await store.restore()
            return store
        }
        let store = await open()
        var draft = NewRenter(name: " Тестовая запись ", iin: "000000000000", phone: "+7 (000) 000-00-00",
                              address: "Тестовый адрес", relativePhone: "+7 000 000 00 01", notes: "Тест")
        let image = root.appendingPathComponent("sample.png")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGNgYGAAAAAEAAH2FzhVAAAAAElFTkSuQmCC")!
        try png.write(to: image)
        let pdf = root.appendingPathComponent("sample.pdf")
        var bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = CGContext(pdf as CFURL, mediaBox: &bounds, nil)!
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        let uploadedImage: RenterUpload
        do { uploadedImage = try .read(image) }
        catch { preconditionFailure("Sample PNG was rejected: \(error)") }
        let uploadedPDF: RenterUpload
        do { uploadedPDF = try .read(pdf) }
        catch { preconditionFailure("Sample PDF was rejected: \(error)") }
        draft.uploads = [.identity: uploadedImage, .drivingLicence: uploadedPDF]
        let pdfBytes = try Data(contentsOf: pdf)
        try fm.removeItem(at: image)
        try fm.removeItem(at: pdf)
        try await store.addRenter(draft)
        try await store.addRenter(draft)
        let id = draft.id.uuidString.lowercased()
        func verify(_ app: FleetStore) throws {
            let people = app.report.state.renters ?? []
            precondition(people.filter { $0.id == id && $0.name == "Тестовая запись" }.count == 1)
            let card = app.localRenter(id: id)!
            let expected = try draft.profile()
            precondition(card == expected)
            let storedPNG = try Data(contentsOf: app.documentURL(for: card, kind: .identity)!)
            let storedPDF = try Data(contentsOf: app.documentURL(for: card, kind: .drivingLicence)!)
            precondition(storedPNG == png && storedPDF == pdfBytes)
        }
        precondition(store.source == .device)
        try verify(store)
        let reopened = await open()
        try verify(reopened)
        do { try await reopened.addRenter(NewRenter(name: "Другая запись", iin: draft.iin)); preconditionFailure("Duplicate") }
        catch RenterError.duplicate {}
        for invalid in [NewRenter(name: " "), NewRenter(name: "A", iin: "12"),
                        NewRenter(name: "A", phone: "abc"), NewRenter(name: "A", relativePhone: "12")] {
            do { try await reopened.addRenter(invalid); preconditionFailure("Invalid fields") }
            catch is RenterError {}
        }
        try await reopened.addRenter(NewRenter(name: "Только ФИО"))
        let imported = root.appendingPathComponent("import.json")
        var snapshot = Envelope.demo().state
        snapshot.renters = [Renter(id: "legacy", name: "Из выгрузки")]
        try JSONEncoder().encode(Envelope(state: snapshot)).write(to: imported)
        await reopened.importFile(imported)
        try verify(reopened)
        precondition(reopened.report.state.renters?.count == 3 && reopened.localRenter(id: "legacy") == nil)
        reopened.showDemo()
        precondition(reopened.localRenter(id: id) == nil && reopened.report.state.renters?.contains { $0.id == id } != true)
        await reopened.showSaved()
        try verify(reopened)
        let invalidFile = root.appendingPathComponent("unreadable.pdf")
        try Data("invalid".utf8).write(to: invalidFile)
        do { _ = try RenterUpload.read(invalidFile); preconditionFailure("Invalid attachment") }
        catch RenterError.unsupportedFile {}
        print("Renter validation, profile fields, both attachments, restart, retry, reimport and demo isolation passed.")
    }
}
