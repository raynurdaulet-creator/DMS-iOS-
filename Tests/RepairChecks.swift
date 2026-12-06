import Foundation

@main
enum RepairChecks {
    @MainActor static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: dir); defaults.removePersistentDomain(forName: suite) }
        let cache = dir.appendingPathComponent("snapshot.json")
        let file = dir.appendingPathComponent("source.json")
        func open() async -> FleetStore {
            let store = FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil)
            await store.restore()
            return store
        }

        let store = await open()
        let data = Data(#"{"state":{"settings":{"currency":"KZT","timezone":"Asia/Almaty"},"cars":[{"id":"test","name":"Тест","plate":"TEST","odometer":50000,"unavailable":false}],"rentals":[],"transactions":[],"services":[{"id":"legacy","carId":"test","date":"2020-01-01","type":"ТО","cost":0}]}}"#.utf8)
        try data.write(to: file)
        await store.importFile(file)
        let car = store.report.garageCars[0]
        let key = GarageArchiveKey(car, demo: false)
        let past = FleetDay.date("2024-05-10")!
        let draft = NewRepair(car: key, date: past, work: " Замена колодок ", cost: "12 500,50",
                              mileage: "42 125", phone: "+7 (000) 000-00-00")
        let id = draft.id.uuidString.lowercased()
        func check(_ current: FleetStore) {
            let repairs = current.report.services.filter { $0.id == id }
            precondition(repairs.count == 1)
            let saved = repairs[0]
            precondition(saved.type == "Замена колодок" && saved.cost == 1_250_050)
            precondition(saved.date == "2024-05-10" && saved.carId == car.id && saved.odometer == 42_125)
            precondition(saved.mechanicPhone == draft.phone && current.report.carsByID[car.id]?.odometer == 50_000)
            precondition(current.report.state.services.contains { $0.id == "legacy" && $0.mechanicPhone == nil })
        }
        try await store.addRepair(draft, currency: "KZT")
        try await store.addRepair(draft, currency: "KZT")
        check(store)
        let reopened = await open()
        check(reopened)
        await reopened.importFile(file)
        check(reopened)
        precondition(reopened.saved?.snapshot.originalJSON == data)
        let matching = reopened.report.state
        try JSONEncoder().encode(Envelope(state: matching)).write(to: file)
        await reopened.importFile(file)
        check(reopened)

        var invalid = draft
        invalid.cost = "-12"
        do { try await reopened.addRepair(invalid, currency: "KZT"); preconditionFailure("Negative cost") } catch RepairError.cost {}
        invalid = draft; invalid.mileage = "2.5"
        do { try await reopened.addRepair(invalid, currency: "KZT"); preconditionFailure("Fractional km") } catch RepairError.mileage {}
        invalid = draft; invalid.phone = "wrong"
        do { try await reopened.addRepair(invalid, currency: "KZT"); preconditionFailure("Invalid phone") } catch RepairError.phone {}
        invalid = draft; invalid.date = Date.now.addingTimeInterval(3 * 86_400)
        do { try await reopened.addRepair(invalid, currency: "KZT"); preconditionFailure("Future date") } catch RepairError.date {}
        invalid = draft; invalid.work = " "
        do { try await reopened.addRepair(invalid, currency: "KZT"); preconditionFailure("Blank work") } catch RepairError.work {}
        invalid = draft; invalid.work = "Другие работы"
        do { try await reopened.addRepair(invalid, currency: "KZT"); preconditionFailure("Changed retry") } catch RepairError.conflict {}

        reopened.showDemo()
        precondition(!reopened.report.services.contains { $0.id == id })
        do { try await reopened.addRepair(draft, currency: "KZT"); preconditionFailure("Mixed sources") } catch RepairError.vehicle {}
        await reopened.showSaved()
        try await reopened.addVehicle(NewVehicle(name: "Новая", plate: "NEW", odometer: "0"))
        let local = reopened.report.garageCars.first { $0.plate == "NEW" }!
        let unit = NewRepair(car: GarageArchiveKey(local, demo: false), work: "Гарантийный ремонт", cost: "0", mileage: "0")
        try await reopened.addRepair(unit, currency: "KZT")
        let warranty = reopened.report.services.first { $0.id == unit.id.uuidString.lowercased() }!
        precondition(warranty.cost == 0 && warranty.odometer == 0 && warranty.mechanicPhone == nil)
        precondition(reopened.report.receipts == 0 && reopened.report.totalDebt == 0)
        print("Repair fields, decimal and zero cost, historical mileage, optional phone, validation, retries, legacy imports, restart and reimport passed.")
    }
}
