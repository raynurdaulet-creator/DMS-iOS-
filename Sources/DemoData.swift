import Foundation

extension Envelope {
    // Generated examples only. Relative dates keep the demo useful throughout the year.
    static func demo(at now: Date = .now) -> Self {
        let zone = "Asia/Almaty"
        let calendar = FleetDay.calendar(in: zone)
        func day(_ offset: Int) -> String {
            FleetDay.key(calendar.date(byAdding: .day, value: offset, to: now) ?? now, zone: zone)
        }
        let cars = [
            Car(id: "demo-a", name: "Toyota Camry", plate: "ДЕМО 01", odometer: 41_820, unavailable: false, nextServiceKm: 45_000),
            Car(id: "demo-b", name: "Hyundai Sonata", plate: "ДЕМО 02", odometer: 28_430, unavailable: false, nextServiceDate: day(12)),
            Car(id: "demo-c", name: "Kia K5", plate: "ДЕМО 03", odometer: 35_610, unavailable: false, nextServiceKm: 36_000),
            Car(id: "demo-d", name: "Hongqi E-QM5", plate: "ДЕМО 04", odometer: 18_200, unavailable: true, nextServiceDate: day(3))
        ]
        let renters = [Renter(id: "demo-person", name: "Демоарендатор")]
        let rentals = [
            Rental(id: "demo-r1", carId: "demo-a", start: day(-2), end: "", rate: 1_900_000, plannedEnd: day(2)),
            Rental(id: "demo-r2", carId: "demo-b", start: day(-1), end: "", rate: 1_800_000, plannedEnd: day(4))
        ]
        let payments = [
            Transaction(id: "demo-p1", type: "payment", date: day(-1), category: "Оплата аренды", amount: 3_800_000, carId: "demo-a", rentalId: "demo-r1", method: "transfer"),
            Transaction(id: "demo-p2", type: "payment", date: day(0), category: "Оплата аренды", amount: 3_600_000, carId: "demo-b", rentalId: "demo-r2", method: "card")
        ]
        let services = [
            Service(id: "demo-s1", carId: "demo-c", date: day(-8), type: "Замена масла", cost: 2_400_000, odometer: 34_800),
            Service(id: "demo-s2", carId: "demo-d", date: day(-12), type: "Диагностика", cost: 1_500_000, odometer: 17_900)
        ]
        return Envelope(state: FleetState(settings: Settings(currency: "KZT", timezone: zone), cars: cars,
                                         rentals: rentals, transactions: payments, services: services, renters: renters))
    }
}
