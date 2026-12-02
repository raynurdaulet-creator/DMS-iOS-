import Foundation

@main
enum ModelChecks {
    static func main() throws {
        let moment = ISO8601DateFormatter().date(from: "2026-12-01T21:00:00Z")!
        let sample = Envelope.demo(at: moment)
        precondition(FleetReport(sample.state, now: moment).activeByCar.count == 2)
        let a = Car(id: "a", name: "A", plate: "A", odometer: 1_000, unavailable: false, nextServiceKm: 1_500)
        let b = Car(id: "b", name: "B", plate: "B", odometer: 0, unavailable: false, nextServiceDate: "2026-12-10")
        let c = Car(id: "c", name: "C", plate: "C", odometer: 0, unavailable: true)
        let r1 = Rental(id: "r1", carId: "a", start: "2026-11-29", end: "", rate: 1_000, openingDebt: 200)
        let r2 = Rental(id: "r2", carId: "b", start: "2026-11-29", end: "2026-11-30", rate: 800)
        func entry(_ id: String, _ type: String, _ day: String, _ amount: Int, _ rental: Rental) -> Transaction {
            Transaction(id: id, type: type, date: day, category: type, amount: amount, carId: rental.carId, rentalId: rental.id)
        }
        let state = FleetState(settings: Settings(currency: "KZT", timezone: "Asia/Almaty"), cars: [a,b,c],
                               rentals: [r1,r2], transactions: [
                                entry("1","payment","2026-12-01",700,r1), entry("2","payment","2026-11-30",2_000,r2),
                                entry("3","charge","2026-12-01",120,r1), entry("4","credit","2026-12-01",20,r1),
                                entry("5","payment","2026-12-03",99,r1), entry("6","expense","2026-12-02",77,r1)],
                               services: [], dayRules: [DayRule(rentalId: "r1", date: "2026-11-30", amount: 0),
                                                       DayRule(rentalId: "r1", date: "2026-12-01", amount: 500)])
        let report = FleetReport(state, now: moment)
        let week = report.receiptsLastWeek
        precondition(week.count == 7 && week.first?.date == "2026-11-26" && week.last?.date == report.today)
        precondition(week.first?.amount == 0 && week.first { $0.date == "2026-11-30" }?.amount == 2_000)
        precondition(week.first { $0.date == "2026-12-01" }?.amount == 700 && week.last?.amount == 0)
        precondition(week.reduce(Decimal.zero) { $0 + $1.amount } == 2_700)
        precondition(report.today == "2026-12-02" && report.serviceDue.map(\.id) == ["a"])
        precondition(report.status(of: a) == .rented && report.status(of: b) == .available && report.status(of: c) == .unavailable)
        precondition(report.monthReceipts == 700 && report.receipts == 2_700)
        // Four inclusive days, one off, one half-rate. Payments, charges and credits affect this rental only.
        precondition(report.debtByRental["r1"] == 2_100 && report.debtByRental["r2"] == 0 && report.totalDebt == 2_100)

        let web = Envelope(state: state, exportedAt: "2026-12-02T09:00:00Z")
        let file = Data([0xEF, 0xBB, 0xBF]) + (try JSONEncoder().encode(web))
        let imported = try Envelope.read(file)
        precondition(imported.version == nil && imported.state.cars.count == 3)
        let partial = #"{"version":1,"state":{"settings":{"currency":"USD"},"cars":[],"rentals":[],"transactions":[],"services":[]}}"#
        let older = try Envelope.read(Data(partial.utf8))
        precondition(older.version == 1 && FleetReport(older.state).receipts == 0)
        let duplicate = FleetState(settings: state.settings, cars: [a,a], rentals: [], transactions: [], services: [])
        do {
            _ = try Envelope.read(JSONEncoder().encode(Envelope(state: duplicate)))
            preconditionFailure("Duplicate identifiers must be rejected")
        } catch FleetError.duplicateIDs {}
        print("Model checks passed.")
    }
}
