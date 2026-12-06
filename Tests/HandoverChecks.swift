import Foundation

@main
enum HandoverChecks {
    @MainActor static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { try? FileManager.default.removeItem(at: root); defaults.removePersistentDomain(forName: suite) }
        let cache = root.appendingPathComponent("cache.json")
        let input = root.appendingPathComponent("source.json")
        func open() async -> FleetStore {
            let store = FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil)
            await store.restore()
            return store
        }
        let app = await open()
        let car = Car(id: "car", name: "Тест", plate: "TEST", odometer: 100, unavailable: true)
        let key = GarageArchiveKey(car, demo: false)
        let date = FleetDay.key(.now, zone: "Asia/Almaty")
        let old = Rental(id: "old", carId: car.id, start: date, end: "", rate: 5000, renterId: "first", startKm: 105)
        let state = FleetState(settings: Settings(currency: "KZT", timezone: "Asia/Almaty"), cars: [car], rentals: [old],
                               transactions: [], services: [], renters: [Renter(id: "first", name: "Первый")])
        let data = try JSONEncoder().encode(Envelope(state: state))
        try data.write(to: input)
        await app.importFile(input)
        let renter = NewRenter(name: "Второй")
        try await app.addRenter(renter)
        let second = renter.id.uuidString.lowercased()
        func event(_ km: Int, _ action: RentalHandover.Action, key target: GarageArchiveKey = key) -> RentalHandover {
            RentalHandover(id: UUID(), car: target, date: date, currency: "KZT", odometer: km, action: action)
        }
        let accept = event(120, .receive(rentalID: old.id, previousBalance: 5000, debt: 1000))
        let issue = event(125, .issue(renterID: second, rate: 7500))
        do { try await app.handover(issue); preconditionFailure("Busy car") } catch HandoverError.changed {}
        do { try await app.handover(event(104, accept.action)); preconditionFailure("Returning below start km") } catch HandoverError.mileage {}
        try await app.handover(accept)
        try await app.handover(accept)
        precondition(app.report.status(of: app.report.carsByID[car.id]!) == .available)
        precondition(app.report.state.rentals[0].end == date && app.report.state.rentals[0].endKm == 120)
        precondition(app.report.totalDebt == 1000 && app.report.receipts == 0 && app.report.handoverTransactions.count == 1)
        for invalid in [event(119, issue.action), event(120, .issue(renterID: "missing", rate: 10))] {
            do { try await app.handover(invalid); preconditionFailure("Invalid issue") } catch is HandoverError {}
        }
        try await app.handover(issue)
        try await app.handover(issue)
        precondition(app.report.activeByCar[car.id]?.renterId == second && app.report.activeByCar[car.id]?.startKm == 125)
        precondition(app.report.carsByID[car.id]?.odometer == 125 && app.report.totalDebt == 8500)
        let month = PaymentMonth(report: app.report, month: FleetDay.date(date)!, carID: car.id)
        precondition(month.rows[0].days.first { $0.id == date }?.choices.count == 2)
        let receipt = RentalPayment(id: UUID(), rentalID: issue.recordID, carID: car.id, currency: "KZT", isDemo: false,
                                    amount: 8000, date: date, method: .cash)
        try await app.recordPayment(receipt)
        precondition(app.report.receipts == 8000 && app.report.balanceByRental[issue.recordID] == -500)
        do { try await app.handover(event(130, .receive(rentalID: issue.recordID, previousBalance: 7500, debt: 0)))
             preconditionFailure("Stale debt")
        } catch HandoverError.changed {}
        let returned = event(130, .receive(rentalID: issue.recordID, previousBalance: -500, debt: 0))
        try await app.handover(returned)
        let restored = await open()
        await restored.importFile(input)
        precondition(restored.report.activeByCar[car.id] == nil && restored.report.carsByID[car.id]?.odometer == 130)
        precondition(restored.report.debtByRental[old.id] == 1000 && restored.report.balanceByRental[issue.recordID] == -500)
        precondition(restored.report.state.rentals.count == 2 && restored.report.receipts == 8000)
        precondition(restored.saved?.snapshot.originalJSON == data)
        restored.showDemo()
        precondition(!restored.report.state.rentals.contains { $0.id == issue.recordID })
        await restored.showSaved()
        let garageCar = NewVehicle(name: "Новая", plate: "NEW", odometer: "12")
        try await restored.addVehicle(garageCar)
        let local = restored.report.garageCars.first { $0.plate == "NEW" }!
        let localKey = GarageArchiveKey(local, demo: false)
        let newRental = event(12, .issue(renterID: second, rate: 100), key: localKey)
        try await restored.setArchived(true, key: localKey)
        do { try await restored.handover(newRental); preconditionFailure("Archived car") } catch HandoverError.changed {}
        try await restored.setArchived(false, key: localKey)
        try await restored.handover(newRental)
        let payment = RentalPayment(id: UUID(), rentalID: newRental.recordID, carID: local.id, currency: "KZT",
                                    isDemo: false, amount: 100, date: date, method: .cash)
        try await restored.recordPayment(payment, quick: true)
        try await restored.undoQuickPayment(payment)
        try await restored.saveDay(LocalDayEdit(rentalID: newRental.recordID, carID: local.id, currency: "KZT", date: date,
                                                isDemo: false, condition: .off, amount: 0, reason: "Тест"))
        precondition(restored.report.debtByRental[newRental.recordID] == 0 && restored.report.receipts == 8000)
        print("Return, editable debt, preserved advance, same-day reissue, local vehicles and renters, archive, calendar, payments, restart and reimport passed.")
    }
}
