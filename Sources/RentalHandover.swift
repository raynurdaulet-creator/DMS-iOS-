import Foundation

enum HandoverMode: String, Identifiable {
    case receive = "Принять"
    case issue = "Сдать"
    var id: Self { self }
    var title: String { rawValue + " машину" }
}

enum HandoverError: LocalizedError {
    case changed, mileage, renter, rate, debt, booking

    var errorDescription: String? {
        switch self {
        case .changed: return "Данные изменились. Откройте форму заново."
        case .mileage: return "Введите текущий пробег. Он не может быть меньше предыдущего."
        case .renter: return "Выберите арендатора из списка."
        case .rate: return "Укажите суточную ставку."
        case .debt: return "Укажите остаток долга. Если долга нет, введите 0."
        case .booking: return "На машину уже запланирована аренда. Проверьте даты в записях автопарка."
        }
    }
}

struct RentalHandover: Codable, Identifiable, Equatable {
    enum Action: Codable, Equatable {
        case issue(renterID: String, rate: Int)
        case receive(rentalID: String, previousBalance: Decimal, debt: Int)
    }

    let id: UUID
    let car: GarageArchiveKey
    let date, currency: String
    let odometer: Int
    let action: Action

    var recordID: String { id.uuidString.lowercased() }

    func validate(in report: FleetReport, demo: Bool) throws {
        guard date == report.today, currency == report.state.settings.currency,
              let vehicle = report.garageCars.first(where: { $0.id == car.carID }),
              GarageArchiveKey(vehicle, demo: demo) == car else { throw HandoverError.changed }
        let active = report.activeByCar[vehicle.id]
        guard (0...10_000_000).contains(odometer), odometer >= max(vehicle.odometer, active?.startKm ?? 0)
        else { throw HandoverError.mileage }
        switch action {
        case let .issue(renterID, rate):
            guard report.status(of: vehicle) == .available else { throw HandoverError.changed }
            guard (report.state.renters ?? []).contains(where: { $0.id == renterID }) else { throw HandoverError.renter }
            guard (0...RentalPayment.maximumAmount).contains(rate) else { throw HandoverError.rate }
            guard !report.state.rentals.contains(where: { $0.carId == vehicle.id && $0.start > date })
            else { throw HandoverError.booking }
        case let .receive(rentalID, previousBalance, debt):
            guard active?.id == rentalID, report.balanceByRental[rentalID] == previousBalance,
                  report.state.rentals.filter({ $0.carId == vehicle.id && $0.start <= date && ($0.end.isEmpty || $0.end > date) }).count == 1
            else { throw HandoverError.changed }
            guard debt >= 0, Decimal(debt) - previousBalance <= Decimal(Int.max),
                  previousBalance - Decimal(debt) <= Decimal(Int.max) else { throw HandoverError.debt }
        }
    }

    // Reapply the operation to the matching car after a restart or a new import.
    func apply(to state: inout FleetState, demo: Bool) {
        guard car.demo == demo, state.settings.currency == currency,
              let i = state.cars.firstIndex(where: { $0.id == car.carID && $0.plateKey == car.plate }) else { return }
        switch action {
        case let .issue(renterID, rate):
            if let existing = state.rentals.first(where: { $0.id == recordID }) {
                guard existing.carId == car.carID, existing.renterId == renterID else { return }
            } else {
                guard (state.renters ?? []).contains(where: { $0.id == renterID }),
                      !state.rentals.contains(where: { $0.carId == car.carID && $0.start <= date && ($0.end.isEmpty || $0.end > date) })
                else { return }
                state.rentals.append(Rental(id: recordID, carId: car.carID, start: date, end: "",
                                            rate: rate, renterId: renterID, startKm: odometer))
            }
        case let .receive(rentalID, previousBalance, debt):
            guard let j = state.rentals.firstIndex(where: { $0.id == rentalID && $0.carId == car.carID }),
                  state.rentals[j].start <= date, state.rentals[j].end.isEmpty || state.rentals[j].end >= date else { return }
            if state.rentals[j].end != date {
                state.rentals[j].end = date
                state.cars[i].unavailable = false
            }
            state.rentals[j].endKm = max(state.rentals[j].endKm ?? 0, odometer)
            let delta = Decimal(debt) == max(0, previousBalance) ? 0 : Decimal(debt) - previousBalance
            if delta != 0, !state.transactions.contains(where: { $0.id == recordID }) {
                let amount = NSDecimalNumber(decimal: abs(delta)).intValue
                state.transactions.append(Transaction(id: recordID, type: delta > 0 ? "charge" : "credit",
                                                       date: date, category: "Корректировка долга при возврате",
                                                       amount: amount, carId: car.carID, rentalId: rentalID))
            }
        }
        state.cars[i].odometer = max(odometer, state.cars[i].odometer)
    }
}
