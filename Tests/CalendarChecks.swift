import Foundation

@main
enum CalendarChecks {
    @MainActor static func main() async throws {
        let car = Car(id: "car", name: "Тест", plate: "DEMO", odometer: 0, unavailable: false)
        let idle = Car(id: "idle", name: "Свободная", plate: "IDLE", odometer: 0, unavailable: false)
        let old = Rental(id: "old", carId: car.id, start: "2024-01-31", end: "2024-02-02", rate: 15000, renterId: "a")
        let new = Rental(id: "new", carId: car.id, start: "2024-02-02", end: "", rate: 20000, renterId: "b")
        let late = Transaction(id: "1", type: "payment", date: "2024-02-04", category: "Оплата", amount: 6000, carId: car.id, rentalId: old.id)
        let part = Transaction(id: "2", type: "payment", date: late.date, category: "Оплата", amount: 2500, carId: car.id, rentalId: new.id)
        let off = DayRule(rentalId: new.id, date: "2024-02-03", amount: 0, kind: "off")
        let special = DayRule(rentalId: new.id, date: late.date, amount: 10000, kind: "custom", reason: "Ремонт")
        let state = FleetState(settings: Settings(currency: "KZT", timezone: "Asia/Almaty"), cars: [car, idle],
                               rentals: [old, new], transactions: [late, part], services: [], dayRules: [off, special],
                               renters: [Renter(id: "a", name: "Бывший водитель"), Renter(id: "b", name: "Новый водитель")])
        let month = FleetDay.date("2024-02-05")!
        let report = FleetReport(state, now: month)
        let table = PaymentMonth(report: report, month: month)
        let row = table.rows[0]
        precondition(table.dates.count == 29 && table.dates.first == "2024-02-01" && table.dates.last == "2024-02-29")
        precondition(PaymentMonth(report: report, month: FleetDay.date("2025-02-01")!).dates.count == 28)
        precondition(row.days[0].quickRental?.id == old.id && row.days[1].choices.count == 2 && row.days[1].quickRental == nil)
        precondition(row.days[2].charged == 0 && row.days[2].quickRental == nil)
        precondition(row.days[3].choices.count == 2 && row.days[3].received == 8500 && row.days[3].charged == 10000)
        precondition(row.days[3].hasShortfall && row.days[3].quickRental == nil)
        precondition(row.days[4].quickRental?.id == new.id && row.days[5].choices.isEmpty)
        precondition(row.charged == 80000 && row.received == 8500 && table.rows[1].debt == 0)
        for query in ["бывший", "новый", "demo"] {
            precondition(PaymentMonth(report: report, month: month, query: query).rows.map(\.id) == [car.id])
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let cache = dir.appendingPathComponent("snapshot.json")
        let file = dir.appendingPathComponent("source.json")
        let original = try JSONEncoder().encode(Envelope(state: state))
        try original.write(to: file)
        func makeStore() -> FleetStore { FleetStore(defaults: defaults, cacheURL: cache, initialDocument: nil) }
        let app = makeStore()
        await app.restore()
        await app.importFile(file)
        let debt = app.report.totalDebt
        func edit(_ kind: DayCondition, amount: Int, date: String = "2024-02-04") -> LocalDayEdit {
            LocalDayEdit(rentalID: new.id, carID: car.id, currency: "KZT", date: date, isDemo: false,
                         condition: kind, amount: amount, reason: "")
        }
        try await app.saveDay(edit(.off, amount: 0))
        precondition(app.report.totalDebt == debt - 10000 && app.report.receipts == 8500)
        let restarted = makeStore()
        await restarted.restore()
        await restarted.importFile(file)
        precondition(restarted.report.totalDebt == app.report.totalDebt && restarted.saved?.snapshot.originalJSON == original)
        try await restarted.saveDay(edit(.regular, amount: 0))
        precondition(restarted.report.totalDebt == debt + 10000)
        try await restarted.saveDay(edit(.custom, amount: 3500))
        precondition(restarted.report.totalDebt == debt - 6500)
        restarted.showDemo()
        precondition(restarted.report.appliedDayEdits.isEmpty)
        await restarted.showSaved()
        func quick(_ date: String = "2024-02-05") -> RentalPayment {
            RentalPayment(id: UUID(), rentalID: new.id, carID: car.id, currency: "KZT", isDemo: false,
                          amount: new.rate, date: date, method: .cash)
        }
        for date in ["2024-02-01","2024-02-02","2024-02-03","2024-02-04","2999-01-01"] {
            do { try await restarted.recordPayment(quick(date), quick: true); preconditionFailure("Invalid quick mark") }
            catch is PaymentError {}
        }
        let receipt = quick()
        try await restarted.recordPayment(receipt, quick: true)
        do { try await app.recordPayment(quick(), quick: true); preconditionFailure("Duplicate quick mark") }
        catch PaymentError.dayChanged {}
        precondition(restarted.report.receipts == 28500)
        try await restarted.undoQuickPayment(receipt)
        let afterUndo = makeStore()
        await afterUndo.restore()
        precondition(afterUndo.report.receipts == 8500 && afterUndo.report.totalDebt == debt - 6500)
        print("Calendar passed: leap months, search, rental handover, late and partial payments, daily overrides, persistence, quick mark and undo.")
    }
}
