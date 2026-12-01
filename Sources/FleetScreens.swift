import SwiftUI

@MainActor
private final class GarageSearch: ObservableObject {
    @Published var query = ""
    @Published var status: CarStatus?
}

struct GarageView: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var search = GarageSearch()

    var body: some View {
        let report = store.report
        let term = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cars = report.state.cars.filter { car in
            (search.status == nil || report.status(of: car) == search.status) &&
            (term.isEmpty || car.name.localizedCaseInsensitiveContains(term) || car.plate.localizedCaseInsensitiveContains(term))
        }
        List {
            if cars.isEmpty {
                ContentUnavailableView(report.state.cars.isEmpty ? "В гараже пока пусто" : "Автомобили не найдены",
                                       systemImage: "car.side",
                                       description: report.state.cars.isEmpty ? nil : Text("Измените поиск или фильтр статуса."))
                    .listRowBackground(Color.clear)
            } else {
                ForEach(cars) { car in
                    NavigationLink { VehicleView(carID: car.id) } label: {
                        CarRow(car: car, status: report.status(of: car))
                    }
                }.listRowBackground(DMSColor.surface)
            }
        }
        .dmsList().navigationTitle("Гараж")
        .searchable(text: $search.query, prompt: "Модель или госномер")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Статус", selection: $search.status) {
                        Text("Все статусы").tag(Optional<CarStatus>.none)
                        ForEach(CarStatus.allCases) { Text($0.rawValue).tag(Optional($0)) }
                    }
                } label: {
                    Label("Фильтр статуса", systemImage: search.status == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
            }
        }
    }
}

struct VehicleView: View {
    @EnvironmentObject private var store: FleetStore
    let carID: String

    var body: some View {
        let report = store.report
        if let car = report.carsByID[carID] {
            List {
                Section {
                    LabeledContent("Статус") { StatusLabel(status: report.status(of: car)) }
                    LabeledContent("Госномер", value: car.plate)
                    LabeledContent("Пробег", value: "\(car.odometer.formatted()) км")
                }.listRowBackground(DMSColor.surface)
                if let rental = report.activeByCar[carID] {
                    Section("Текущая аренда") {
                        LabeledContent("Начало", value: FleetDay.display(rental.start))
                        if let end = rental.plannedEnd, !end.isEmpty {
                            LabeledContent("Возврат по плану", value: FleetDay.display(end))
                        }
                        LabeledContent("Ставка в сутки", value: report.money(Decimal(rental.rate)))
                        LabeledContent("Долг по аренде", value: report.money(report.debtByRental[rental.id] ?? 0))
                    }.listRowBackground(DMSColor.surface)
                }
                if let date = car.nextServiceDate, !date.isEmpty {
                    Section("Следующее ТО") {
                        LabeledContent("Дата", value: FleetDay.display(date))
                        if let km = car.nextServiceKm, km > 0 { LabeledContent("При пробеге", value: "\(km.formatted()) км") }
                    }.listRowBackground(DMSColor.surface)
                } else if let km = car.nextServiceKm, km > 0 {
                    Section("Следующее ТО") {
                        LabeledContent("При пробеге", value: "\(km.formatted()) км")
                    }.listRowBackground(DMSColor.surface)
                }
                let payments = report.payments.lazy.filter { $0.carId == car.id }.prefix(5)
                if !payments.isEmpty {
                    Section("Последние оплаты") {
                        ForEach(Array(payments)) { PaymentRow(entry: $0, report: report, showCar: false) }
                    }.listRowBackground(DMSColor.surface)
                }
                let services = report.services.lazy.filter { $0.carId == car.id }.prefix(5)
                if !services.isEmpty {
                    Section("История ТО") {
                        ForEach(Array(services)) { entry in
                            LedgerRow(title: entry.type, detail: FleetDay.display(entry.date), amount: report.money(Decimal(entry.cost)))
                        }
                    }.listRowBackground(DMSColor.surface)
                }
            }
            .dmsList().navigationTitle(car.name).navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Автомобиль отсутствует в этих данных", systemImage: "car.side")
        }
    }
}

struct LedgerRow: View {
    let title, detail, amount: String
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { descriptionText; Spacer(minLength: 8); amountText }
            VStack(alignment: .leading, spacing: 6) { descriptionText; amountText }
        }
        .padding(.vertical, 3).accessibilityElement(children: .combine)
    }
    private var amountText: some View { Text(amount).font(.subheadline.weight(.semibold)).monospacedDigit() }
    private var descriptionText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.medium))
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct PaymentRow: View {
    let entry: Transaction
    let report: FleetReport
    var showCar = true

    var body: some View {
        let name = showCar ? report.carLabel(entry.carId) : nil
        LedgerRow(title: name ?? entry.category,
                  detail: [FleetDay.display(entry.date), name == nil ? nil : entry.category].compactMap { $0 }.joined(separator: " · "),
                  amount: report.money(Decimal(entry.amount)))
    }
}

struct PaymentsView: View {
    @EnvironmentObject private var store: FleetStore
    @SceneStorage("dms.payments.monthOnly") private var monthOnly = false

    var body: some View {
        let report = store.report
        let items = monthOnly ? report.payments.filter { $0.date.prefix(7) == report.today.prefix(7) } : report.payments
        List {
            Section {
                Picker("Период", selection: $monthOnly) {
                    Text("Всё время").tag(false)
                    Text("Этот месяц").tag(true)
                }.pickerStyle(.segmented)
                LabeledContent("Поступления", value: report.money(monthOnly ? report.monthReceipts : report.receipts))
                    .font(.headline)
            }.listRowBackground(DMSColor.surface)
            Section("Платежи") {
                if items.isEmpty {
                    ContentUnavailableView("За этот период оплат нет", systemImage: "wallet.bifold")
                } else {
                    ForEach(items) { PaymentRow(entry: $0, report: report) }
                }
            }.listRowBackground(DMSColor.surface)
        }.dmsList().navigationTitle("Оплаты")
    }
}

struct ServiceView: View {
    @EnvironmentObject private var store: FleetStore

    var body: some View {
        let report = store.report
        List {
            if !report.serviceDue.isEmpty {
                Section {
                    ForEach(report.serviceDue) { car in
                        NavigationLink { VehicleView(carID: car.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(car.name).font(.headline)
                                Text(schedule(for: car)).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: { Text("Ближайшее ТО") }
                  footer: { Text("В течение 7 дней или через 500 км, включая просроченное ТО.") }
                  .listRowBackground(DMSColor.surface)
            }
            Section("История обслуживания") {
                if report.services.isEmpty {
                    ContentUnavailableView("Записей о ТО пока нет", systemImage: "wrench.and.screwdriver")
                } else {
                    ForEach(report.services) { item in
                        LedgerRow(title: item.type,
                                  detail: [report.carLabel(item.carId), FleetDay.display(item.date)].compactMap { $0 }.joined(separator: " · "),
                                  amount: report.money(Decimal(item.cost)))
                    }
                }
            }.listRowBackground(DMSColor.surface)
        }.dmsList().navigationTitle("Обслуживание")
    }

    private func schedule(for car: Car) -> String {
        let date = car.nextServiceDate.flatMap { $0.isEmpty ? nil : FleetDay.display($0) }
        let km = car.nextServiceKm.flatMap { $0 > 0 ? "\($0.formatted()) км" : nil }
        return [date, km].compactMap { $0 }.joined(separator: " · ")
    }
}
