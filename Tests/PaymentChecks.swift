import Foundation

@main
enum PaymentChecks {
    @MainActor static func main() async throws {
        for (text, expected) in [("12 000", 1_200_000), ("12\u{202f}000,50", 1_200_050),
                                 ("1\u{a0}234.05", 123_405), (" 0,01 ", 1), ("12.5", 1_250),
                                 ("1000000000", RentalPayment.maximumAmount)] {
            precondition(RentalPayment.minorUnits(text) == expected)
        }
        for text in ["", "0", "0,00", "-1", "+10", "1 2", "1e3", "12,", "1.234", "1,2.3", "2x",
                     "1000000000.01", "999999999999999999999999", "5\n2"] {
            precondition(RentalPayment.minorUnits(text) == nil)
        }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dataDir = dir.appendingPathComponent("data")
        try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        let suite = "dms.payment-checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: dir) }
        let cache = dir.appendingPathComponent("snapshot.json")
        func store() -> FleetStore { FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil) }
        let today = FleetDay.key(.now, zone: "Asia/Almaty")
        let car = Car(id: "car", name: "Тест", plate: "ТЕСТ", odometer: 0, unavailable: false)
        let rent = Rental(id: "rent", carId: car.id, start: today, end: "", rate: 20_000)
        let closed = Rental(id: "past", carId: car.id, start: today, end: today, rate: 2_500)
        func snapshot(currency: String = "KZT", rentals: [Rental]? = nil, transactions: [Transaction] = []) throws -> Data {
            let state = FleetState(settings: Settings(currency: currency, timezone: "Asia/Almaty"), cars: [car],
                                   rentals: rentals ?? [rent, closed], transactions: transactions, services: [])
            return try JSONEncoder().encode(Envelope(state: state))
        }
        let json = dataDir.appendingPathComponent("autopark-check.json")
        let original = try snapshot()
        try original.write(to: json)
        let zip = dir.appendingPathComponent("fleet.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = dir
        process.arguments = ["-q", zip.path, "data/autopark-check.json"]
        try process.run()
        process.waitUntilExit()
        precondition(process.terminationStatus == 0)

        let app = store()
        await app.restore()
        await app.importFile(zip)
        let initial = app.report
        func payment(_ amount: Int, id: UUID = UUID(), date: String? = nil,
                     rental: Rental? = nil, currency: String = "KZT", isDemo: Bool = false) -> RentalPayment {
            let target = rental ?? rent
            return RentalPayment(id: id, rentalID: target.id, carID: target.carId, currency: currency,
                                 isDemo: isDemo, amount: amount, date: date ?? today, method: .cash)
        }
        let first = payment(1_025)
        try await app.recordPayment(first)
        try await app.recordPayment(first)
        precondition(app.report.payments == [first.transaction] && app.report.addedPayments == [first.transaction])
        precondition(app.report.debtByRental[rent.id] == 18_975 && app.report.debtByRental[closed.id] == 2_500)
        precondition(app.report.receipts == initial.receipts + 1_025 && app.report.monthReceipts == 1_025)
        precondition(app.saved?.snapshot.originalJSON == original)

        // Two legitimate payments may have the same amount, day and rental.
        let second = payment(1_025)
        try await app.recordPayment(second)
        let overpayment = payment(3_000, rental: closed)
        try await app.recordPayment(overpayment)
        precondition(app.report.payments == [overpayment.transaction, second.transaction, first.transaction])
        precondition(app.report.debtByRental[closed.id] == 0 && app.report.debtByRental[rent.id] == 17_950)
        precondition(app.report.totalDebt == 17_950 && app.report.receipts == 5_050)

        for bad in [payment(0), payment(-10), payment(RentalPayment.maximumAmount + 1),
                    payment(1, date: "9999-12-31"), payment(1, date: "2025-02-30"),
                    payment(1, id: first.id), payment(1, currency: "USD"), payment(1, isDemo: true)] {
            do { try await app.recordPayment(bad); preconditionFailure("Accepted invalid payment") }
            catch is PaymentError {}
        }
        let reopened = store()
        await reopened.restore()
        precondition(reopened.source == .file && reopened.report.payments == app.report.payments)
        await reopened.importFile(zip)
        precondition(reopened.report.receipts == 5_050 && reopened.saved?.snapshot.originalJSON == original)

        try snapshot(transactions: [first.transaction]).write(to: json)
        await reopened.importFile(json)
        precondition(reopened.report.payments.count == 3 && reopened.report.addedPayments.count == 2)
        precondition(reopened.report.receipts == 5_050)
        for other in [try snapshot(currency: "USD"), try snapshot(rentals: [])] {
            try other.write(to: json)
            await reopened.importFile(json)
            precondition(reopened.report.payments.isEmpty)
        }
        await reopened.importFile(zip)
        precondition(reopened.report.receipts == 5_050)
        reopened.showDemo()
        let sampleCount = reopened.report.payments.count
        let sample = payment(100, rental: reopened.report.state.rentals[0], isDemo: true)
        try await reopened.recordPayment(sample)
        precondition(reopened.report.payments.count == sampleCount + 1)
        let demoRestart = store()
        await demoRestart.restore()
        precondition(demoRestart.source == .demo && demoRestart.report.addedPayments == [sample.transaction])
        await demoRestart.showSaved()
        precondition(demoRestart.report.payments.count == 3 && demoRestart.report.receipts == 5_050)

        // Separate store instances can record different receipts at the same time.
        let parallelCache = dir.appendingPathComponent("parallel.json")
        func parallelStore() -> FleetStore { FleetStore(defaults: defaults, cacheURL: parallelCache, initialDocument: nil) }
        let a = parallelStore(), b = parallelStore()
        await a.restore()
        await a.importFile(zip)
        await b.restore()
        let pastDate = "2001-01-01"
        let pastCar = Rental(id: "old", carId: car.id, start: pastDate, end: pastDate, rate: 5_000)
        try snapshot(rentals: [pastCar, rent]).write(to: json)
        await a.importFile(json)
        await b.importFile(json)
        let historical = payment(500, date: pastDate, rental: pastCar)
        let current = payment(250)
        async let historicalWrite: Void = a.recordPayment(historical)
        async let currentWrite: Void = b.recordPayment(current)
        _ = try await (historicalWrite, currentWrite)
        let combined = parallelStore()
        await combined.restore()
        precondition(combined.report.payments == [current.transaction, historical.transaction])
        precondition(combined.report.receipts == 750 && combined.report.monthReceipts == 250)
        precondition(combined.report.debtByRental[pastCar.id] == 4_500)

        // A failed journal write must leave both the previous data and report untouched.
        let ledger = cache.deletingPathExtension().appendingPathExtension("payments.json")
        let inaccessible = Data("invalid local ledger".utf8)
        try inaccessible.write(to: ledger)
        do { try await demoRestart.recordPayment(payment(100)); preconditionFailure("Replaced unreadable journal") }
        catch is DecodingError {}
        let untouched = try Data(contentsOf: ledger)
        precondition(untouched == inaccessible && demoRestart.report.receipts == 5_050 && !demoRestart.busy)
        print("Payments passed: amounts, receipts, balances, retries, ZIP reimport, restart and isolated demo.")
    }
}
