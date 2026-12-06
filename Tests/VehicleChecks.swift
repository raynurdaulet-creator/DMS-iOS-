import Foundation

@main
enum VehicleChecks {
    @MainActor static func main() async throws {
        precondition(GaragePhoto(modelName: "Chevrolet DAMAS-02") == .damas)
        precondition(GaragePhoto(modelName: "Дамас 2") == .damas)
        precondition(GaragePhoto(modelName: "LABO345") == .labo)
        precondition(GaragePhoto(modelName: "Шевроле Лабо") == .labo)
        precondition(GaragePhoto(modelName: "Laboratory") == nil)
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
        let extra = NewVehicle(name: "Третья машина", plate: "TEST 004")
        try await reopened.addVehicle(extra)
        do {
            try await reopened.addVehicle(NewVehicle(name: "Другая", plate: "test003"))
            preconditionFailure("Duplicate imported registration")
        } catch GarageError.duplicatePlate {}
        await reopened.importFile(file)
        let restored = makeStore()
        await restored.restore()
        precondition(restored.report.state.cars.count == 3 && restored.report.addedCars.count == 2)
        let samePlate = try NewVehicle(name: "Обновлённая", plate: "TEST001").car()
        original.cars = [another, samePlate]
        try JSONEncoder().encode(Envelope(state: original)).write(to: file)
        await restored.importFile(file)
        precondition(restored.report.state.cars.count == 3 && restored.report.carsByID[samePlate.id] != nil)
        precondition(restored.report.addedCars.map(\.id) == [extra.id.uuidString.lowercased()])
        print("Vehicles passed: fresh garage, validation, retries, deduplication, report, calendar, demo isolation, restart and reimport.")
    }
}
