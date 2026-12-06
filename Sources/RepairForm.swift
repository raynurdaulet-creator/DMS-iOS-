import SwiftUI

@MainActor
private final class RepairDraft: ObservableObject {
    @Published var value = NewRepair()
    @Published var saving = false
    @Published var error: String?
    let currency: String
    let timezone: String?

    init(settings: Settings) {
        currency = settings.currency
        timezone = settings.timezone
    }
}

struct RepairForm: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: RepairDraft

    init(settings: Settings) {
        _draft = StateObject(wrappedValue: RepairDraft(settings: settings))
    }

    var body: some View {
        let cars = store.report.garageCars
        let calendar = FleetDay.calendar(in: draft.timezone)
        NavigationStack {
            Form {
                if cars.isEmpty {
                    ContentUnavailableView("Гараж пуст", systemImage: "car.side",
                                           description: Text("Чтобы записать ремонт, добавьте машину в гараж."))
                } else {
                    Section("Автомобиль") {
                        Picker("Машина", selection: $draft.value.car) {
                            Text("Выберите машину").tag(nil as GarageArchiveKey?)
                            ForEach(cars) { car in
                                Text(car.name + " · " + car.plate)
                                    .tag(Optional(GarageArchiveKey(car, demo: store.source == .demo)))
                            }
                        }.pickerStyle(.navigationLink)
                        DatePicker("Дата ремонта", selection: $draft.value.date, in: ...Date.now, displayedComponents: .date)
                            .environment(\.calendar, calendar).environment(\.timeZone, calendar.timeZone)
                        LabeledContent("Пробег при ремонте, км") {
                            TextField("Пробег", text: $draft.value.mileage)
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                    Section("Выполненные работы") {
                        TextField("Что было сделано?", text: $draft.value.work, axis: .vertical).lineLimit(2...6)
                        LabeledContent("Стоимость, " + draft.currency) {
                            TextField("Сумма", text: $draft.value.cost)
                                .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        }
                    }
                    Section("Телефон мастера") {
                        TextField("Необязательно", text: $draft.value.phone)
                            .keyboardType(.phonePad).textContentType(.telephoneNumber)
                            .accessibilityLabel("Телефон мастера")
                    }
                }
            }
            .disabled(draft.saving)
            .navigationTitle("Ремонт").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(draft.saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить", action: save)
                        .disabled(draft.saving || store.busy || draft.value.car == nil ||
                                  draft.value.work.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                                  draft.value.cost.isEmpty || draft.value.mileage.isEmpty)
                }
            }
            .alert("Не удалось сохранить ремонт", isPresented: Binding(
                get: { draft.error != nil }, set: { if !$0 { draft.error = nil } }
            )) { Button("ОК") {} } message: { Text(draft.error ?? "") }
        }
        .interactiveDismissDisabled(draft.saving)
    }

    private func save() {
        guard !draft.saving else { return }
        draft.saving = true
        Task {
            defer { draft.saving = false }
            do { try await store.addRepair(draft.value, currency: draft.currency); dismiss() }
            catch { draft.error = error.localizedDescription }
        }
    }
}

struct ServiceHistoryLink: View {
    let item: Service
    let report: FleetReport
    var showCar = true

    var body: some View {
        let vehicle = report.carsByID[item.carId].map { $0.name + " · " + $0.plate }
        let detail = [showCar ? vehicle : nil, FleetDay.display(item.date),
                      item.odometer.map { "\($0.formatted()) км" }].compactMap { $0 }.joined(separator: " · ")
        NavigationLink {
            List {
                Section("Выполненные работы") {
                    Text(item.type)
                    if let notes = item.notes, !notes.isEmpty { Text(notes) }
                }
                Section {
                    if let vehicle { LabeledContent("Машина", value: vehicle) }
                    LabeledContent("Дата", value: FleetDay.display(item.date))
                    if let km = item.odometer { LabeledContent("Пробег при ремонте", value: "\(km.formatted()) км") }
                    LabeledContent("Стоимость", value: report.money(Decimal(item.cost)))
                    if let phone = item.mechanicPhone, !phone.isEmpty {
                        LabeledContent("Телефон мастера") { Text(phone).textSelection(.enabled) }
                    }
                }
            }
            .dmsList().navigationTitle("Обслуживание").navigationBarTitleDisplayMode(.inline)
        } label: {
            LedgerRow(title: item.type, detail: detail, amount: report.money(Decimal(item.cost)))
        }
    }
}
