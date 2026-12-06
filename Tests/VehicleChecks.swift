import Foundation

@main
enum VehicleChecks {
    @MainActor static func main() async throws {
        precondition(GarageModel(modelName: "Chevrolet DAMAS-02") == .damas)
        precondition(GarageModel(modelName: "Дамас 2") == .damas)
        precondition(GarageModel(modelName: "LABO345") == .labo)
        precondition(GarageModel(modelName: "Шевроле Лабо") == .labo)
        precondition(GarageModel(modelName: "Laboratory") == nil)
        precondition(GarageModel.allCases.map(\.title) == ["Damas", "Labo", "FAW T80"])
        for model in GarageModel.allCases { precondition(GarageModel(modelName: model.title) == model) }
        for name in ["FAW T-80", "ФАВ Т80", "fawt80", "FAW T80 003"] {
            precondition(GarageModel(modelName: name) == .fawT80)
        }
        precondition(GarageModel(modelName: "FAW T800") == nil)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let cache = dir.appendingPathComponent("snapshot.json")
        func makeStore() -> FleetStore { FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil) }
        let store = makeStore()
        await store.restore()
        let input = NewVehicle(name: "  Тестовая машина ", plate: " test 001 ", odometer: "45 123")
        let id = input.id.uuidString.lowercased()
        try await store.addVehicle(input)
        guard let car = store.report.carsByID[id] else { preconditionFailure("Missing new vehicle") }
        precondition(store.source == .device && store.report.state.cars.count == 1 && car.odometer == 45123)
        precondition(car.name == "Тестовая машина" && car.plate == "TEST 001" && store.report.status(of: car) == .available)
        precondition(PaymentMonth(report: store.report, month: .now).rows.map(\.id) == [id])
        try await store.addVehicle(input)
        for invalid in [NewVehicle(name: "Другой", plate: "Test-001"), NewVehicle(name: "", plate: "TEST 002"),
                        NewVehicle(name: "A", plate: "-"), NewVehicle(name: "A", plate: "TEST 002", odometer: "-3"),
                        NewVehicle(name: "A", plate: "TEST 002", odometer: "10000001")] {
            do { try await store.addVehicle(invalid); preconditionFailure("Unexpected successful addition") }
            catch is GarageError {}
        }
        store.showDemo()
        precondition(store.report.carsByID[id] == nil)
        let demo = makeStore()
        await demo.restore()
        precondition(demo.source == .demo && demo.report.carsByID[id] == nil)
        await demo.showSaved()
        precondition(demo.source == .device && demo.report.carsByID[id]?.odometer == 45123)
        let reopened = makeStore()
        await reopened.restore()
        precondition(reopened.source == .device && reopened.report.state.cars.count == 1)

        var original = SavedFleet.localGarage().snapshot.state
        let another = try NewVehicle(name: "Импортированный", plate: "TEST 003").car()
        original.cars = [another]
        let file = dir.appendingPathComponent("source.json")
        let data = try JSONEncoder().encode(Envelope(state: original))
        try data.write(to: file)
        await reopened.importFile(file)
        precondition(reopened.source == .file && reopened.report.state.cars.count == 2 && reopened.saved?.snapshot.originalJSON == data)
        let extra = NewVehicle(name: GarageModel.fawT80.title, plate: "TEST 004")
        try await reopened.addVehicle(extra)
        do {
            try await reopened.addVehicle(NewVehicle(name: "Другая", plate: "test003"))
            preconditionFailure("Duplicate imported registration")
        } catch GarageError.duplicatePlate {}
        await reopened.importFile(file)
        let restored = makeStore()
        await restored.restore()
        precondition(restored.report.state.cars.count == 3 && restored.report.addedCars.count == 2)
        let faw = restored.report.carsByID[extra.id.uuidString.lowercased()]!
        precondition(GarageModel(modelName: faw.name) == .fawT80 && faw.plate == "TEST 004")
        precondition(PaymentMonth(report: restored.report, month: .now, carID: faw.id).rows.first?.car.name == "FAW T80")
        let samePlate = try NewVehicle(name: "Обновлённая", plate: "TEST001").car()
        original.cars = [another, samePlate]
        try JSONEncoder().encode(Envelope(state: original)).write(to: file)
        await restored.importFile(file)
        precondition(restored.report.state.cars.count == 3 && restored.report.carsByID[samePlate.id] != nil)
        precondition(restored.report.addedCars.map(\.id) == [extra.id.uuidString.lowercased()])
        let deviceKey = GarageArchiveKey(restored.report.addedCars[0], demo: false)
        try await restored.setArchived(true, key: deviceKey)
        try await restored.setArchived(true, key: deviceKey)
        precondition(restored.report.archivedCars.map(\.id) == [deviceKey.carID])
        precondition(!restored.report.garageCars.contains { $0.id == deviceKey.carID })
        await restored.importFile(file)
        let afterArchive = makeStore()
        await afterArchive.restore()
        precondition(afterArchive.report.archivedCars.map(\.id) == [deviceKey.carID])
        precondition(PaymentMonth(report: afterArchive.report, month: .now, carID: deviceKey.carID).rows.isEmpty)
        try await afterArchive.setArchived(false, key: deviceKey)
        precondition(afterArchive.report.garageCars.count == 3 && afterArchive.report.archivedCars.isEmpty)

        let example = Envelope.demo()
        try JSONEncoder().encode(example).write(to: file)
        await afterArchive.importFile(file)
        let before = afterArchive.report
        let rented = before.state.cars.first { before.status(of: $0) == .rented }!
        let importedKey = GarageArchiveKey(rented, demo: false)
        try await afterArchive.setArchived(true, key: importedKey)
        let after = afterArchive.report
        precondition(after.archivedCars.map(\.id) == [rented.id] && after.garageCars.count == before.garageCars.count - 1)
        precondition(after.totalDebt == before.totalDebt && after.receipts == before.receipts && after.payments.map(\.id) == before.payments.map(\.id))
        precondition(after.activeByCar[rented.id]?.id == before.activeByCar[rented.id]?.id && after.services.map(\.id) == before.services.map(\.id))
        let receipt = before.payments.first { $0.carId == rented.id }!
        let paidMonth = FleetDay.date(receipt.date)!
        let originalRow = PaymentMonth(report: before, month: paidMonth, carID: rented.id).rows[0]
        let remaining = PaymentMonth(report: after, month: paidMonth).rows
        precondition(remaining.map(\.id) == before.garageCars.filter { $0.id != rented.id }.map(\.id))
        precondition(PaymentMonth(report: after, month: paidMonth, query: rented.plate).rows.isEmpty)
        precondition(PaymentMonth(report: after, month: paidMonth, carID: rented.id).rows.isEmpty)
        afterArchive.showDemo()
        precondition(afterArchive.report.archivedCars.isEmpty)
        do { try await afterArchive.setArchived(false, key: importedKey); preconditionFailure("Wrong fleet") }
        catch GarageError.changedVehicle {}
        await afterArchive.showSaved()
        precondition(afterArchive.report.archivedCars.map(\.id) == [rented.id])
        try await afterArchive.setArchived(false, key: importedKey)
        precondition(afterArchive.report.garageCars.map(\.id) == before.garageCars.map(\.id))
        let returnedRow = PaymentMonth(report: afterArchive.report, month: paidMonth, carID: rented.id).rows[0]
        precondition(returnedRow.received == originalRow.received && returnedRow.charged == originalRow.charged && returnedRow.debt == originalRow.debt)
        precondition(returnedRow.days.flatMap(\.payments).contains(receipt))
        print("Vehicles passed: fresh garage, validation, retries, deduplication, report, calendar, demo isolation, restart and reimport.")
    }
}
