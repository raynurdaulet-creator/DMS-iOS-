import SwiftUI

@MainActor
final class HandoverPresentation: ObservableObject {
    @Published var mode: HandoverMode?
}

@MainActor
private final class HandoverDraft: ObservableObject {
    let id = UUID()
    @Published var carID = ""
    @Published var renterID = ""
    @Published var mileage = ""
    @Published var amount = ""
    @Published var error: String?
    var selectedCar: GarageArchiveKey?
    var date = ""
    var currency = ""
    var rentalID = ""
    var balance = Decimal.zero

    func select(_ car: Car?, report: FleetReport, demo: Bool, mode: HandoverMode) {
        selectedCar = car.map { GarageArchiveKey($0, demo: demo) }
        date = report.today
        currency = report.state.settings.currency
        guard let car else { return }
        let active = report.activeByCar[car.id]
        mileage = String(max(car.odometer, active?.startKm ?? 0))
        if mode == .receive {
            rentalID = active?.id ?? ""
            balance = report.balanceByRental[rentalID] ?? 0
            amount = shortAmount(max(0, balance))
        } else {
            let past = report.state.rentals.filter { $0.carId == car.id && $0.start <= report.today }
            let recent = past.reversed().max { $0.start < $1.start }
            amount = recent.map { shortAmount(Decimal($0.rate)) } ?? ""
        }
    }

    func event(_ mode: HandoverMode) throws -> RentalHandover {
        guard let selectedCar, selectedCar.carID == carID else { throw HandoverError.changed }
        let digits = mileage.filter { !$0.isWhitespace }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let km = Int(digits)
        else { throw HandoverError.mileage }
        guard let minor = RentalPayment.minorUnits(amount, allowingZero: true)
        else { throw mode == .issue ? HandoverError.rate : HandoverError.debt }
        let action: RentalHandover.Action = mode == .receive
            ? .receive(rentalID: rentalID, previousBalance: balance, debt: minor)
            : .issue(renterID: renterID, rate: minor)
        return RentalHandover(id: id, car: selectedCar, date: date, currency: currency, odometer: km, action: action)
    }
}

struct HandoverForm: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft = HandoverDraft()
    let mode: HandoverMode

    var body: some View {
        let report = store.report
        let cars = report.garageCars.filter { report.status(of: $0) == (mode == .receive ? .rented : .available) }
        let renters = (report.state.renters ?? []).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        NavigationStack {
            Form {
                if cars.isEmpty {
                    Text(mode == .receive ? "Сейчас нет машин в аренде." : "Сейчас нет свободных машин.")
                } else {
                    Section("Автомобиль") {
                        Picker("Машина", selection: $draft.carID) {
                            Text("Выберите машину").tag("")
                            ForEach(cars) { car in Text(car.name + " · " + car.plate).tag(car.id) }
                        }.pickerStyle(.navigationLink)
                        if !draft.carID.isEmpty {
                            LabeledContent("Пробег, км") {
                                TextField("Пробег", text: $draft.mileage).keyboardType(.numberPad)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                    }
                    if mode == .issue {
                        Section("Арендатор") {
                            if renters.isEmpty {
                                Text("Сначала добавьте человека во вкладке «Арендаторы».").foregroundStyle(.secondary)
                            } else {
                                Picker("Арендатор", selection: $draft.renterID) {
                                    Text("Выберите арендатора").tag("")
                                    ForEach(renters) { person in
                                        VStack(alignment: .leading) {
                                            Text(person.name)
                                            if let phone = person.phone, !phone.isEmpty { Text(phone).font(.caption).foregroundStyle(.secondary) }
                                        }.tag(person.id)
                                    }
                                }.pickerStyle(.navigationLink)
                            }
                        }
                    }
                    if !draft.carID.isEmpty {
                        Section {
                            LabeledContent(mode == .receive ? "Остаток долга" : "Ставка за сутки") {
                                TextField(report.state.settings.currency, text: $draft.amount)
                                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                    .accessibilityLabel(mode == .receive ? "Остаток долга" : "Ставка за сутки")
                            }
                        } header: { Text(report.state.settings.currency) } footer: {
                            if mode == .receive {
                                Text("По учёту: " + report.money(max(0, draft.balance)) + ". Изменение остатка сохранится как корректировка долга. Полученные деньги внесите в «Оплатах».")
                            } else {
                                Text("Проверьте ставку для новой аренды. Для бесплатной аренды укажите 0.")
                            }
                        }
                    }
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(store.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode.rawValue) {
                        Task {
                            do { try await store.handover(draft.event(mode)); dismiss() }
                            catch { draft.error = error.localizedDescription }
                        }
                    }.disabled(store.busy || !cars.contains { $0.id == draft.carID } || draft.mileage.isEmpty ||
                               draft.amount.isEmpty || (mode == .issue && draft.renterID.isEmpty))
                }
            }
            .interactiveDismissDisabled(store.busy)
            .onChange(of: draft.carID) { _, id in
                draft.select(cars.first { $0.id == id }, report: report, demo: store.source == .demo, mode: mode)
            }
            .alert("Не удалось сохранить", isPresented: Binding(
                get: { draft.error != nil }, set: { if !$0 { draft.error = nil } }
            )) { Button("ОК") {} } message: { Text(draft.error ?? "") }
        }
    }
}
