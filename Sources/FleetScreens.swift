import SwiftUI

@MainActor
private final class GarageSearch: ObservableObject {
    @Published var query = ""
    @Published var status: CarStatus?
    @Published var adding = false
    @Published var showingArchive = false
}

struct GarageView: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var search = GarageSearch()

    var body: some View {
        let report = store.report
        let term = search.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cars = report.garageCars.filter { car in
            (search.status == nil || report.status(of: car) == search.status) &&
            (term.isEmpty || car.name.localizedCaseInsensitiveContains(term) || car.plate.localizedCaseInsensitiveContains(term))
        }
        ScrollView {
            if report.garageCars.isEmpty {
                ContentUnavailableView {
                    Label("В гараже пока пусто", systemImage: "car.side")
                } description: {
                    Text(report.archivedCars.isEmpty ? "Добавьте первую машину, чтобы вести учёт." : "Машину можно вернуть из архива.")
                } actions: {
                    Button("Добавить машину") { search.adding = true }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Menu {
                            Picker("Статус", selection: $search.status) {
                                Text("Все машины").tag(Optional<CarStatus>.none)
                                ForEach(CarStatus.allCases) { Text($0.rawValue).tag(Optional($0)) }
                            }
                        } label: {
                            Label(search.status?.rawValue ?? "Все машины", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        }
                        .accessibilityLabel("Фильтр статуса")
                        .accessibilityValue(search.status?.rawValue ?? "Все машины")
                        Spacer()
                        Text(cars.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                            .accessibilityLabel("Машин в гараже с текущим фильтром: \(cars.count)")
                    }
                    if cars.isEmpty {
                        ContentUnavailableView {
                            Label("Автомобили не найдены", systemImage: "magnifyingglass")
                        } description: {
                            Text("Попробуйте другой госномер или статус.")
                        } actions: {
                            Button("Сбросить поиск и фильтр") {
                                search.query = ""
                                search.status = nil
                            }
                        }
                    } else {
                        GarageGrid(cars: cars, report: report)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 20)
            }
        }
        .background(DMSColor.screen)
        .navigationTitle("Гараж")
        .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Модель или госномер")
        .sheet(isPresented: $search.adding) {
            AddVehicleForm {
                search.query = ""
                search.status = nil
            }
        }
        .sheet(isPresented: $search.showingArchive) { GarageArchiveView() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Архив") { search.showingArchive = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { search.adding = true } label: {
                    Label("Добавить машину", systemImage: "plus")
                }.disabled(store.restoring || store.busy)
            }
        }
    }
}

@MainActor
private final class GarageArchiveAction: ObservableObject {
    @Published var selected: GarageArchiveKey?
    @Published var failure: String?
}

private struct GarageArchiveView: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var action = GarageArchiveAction()

    var body: some View {
        NavigationStack {
            List(store.report.archivedCars) { car in
                VStack(alignment: .leading, spacing: 5) {
                    Text(car.name).font(.headline)
                    Text(car.plate).font(.subheadline).foregroundStyle(.secondary)
                    Button("Вернуть в гараж") {
                        let key = GarageArchiveKey(car, demo: store.source == .demo)
                        Task {
                            do { try await store.setArchived(false, key: key) }
                            catch { action.failure = error.localizedDescription }
                        }
                    }
                    .buttonStyle(.borderless).disabled(store.busy)
                    .accessibilityLabel("Вернуть в гараж: " + car.name + ", " + car.plate)
                }
            }
            .dmsList().navigationTitle("Архив")
            .overlay {
                if store.report.archivedCars.isEmpty {
                    ContentUnavailableView("Архив пуст", systemImage: "archivebox")
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .alert("Не удалось вернуть машину", isPresented: Binding(get: { action.failure != nil }, set: { if !$0 { action.failure = nil } })) {
                Button("Закрыть", role: .cancel) {}
            } message: { Text(action.failure ?? "") }
        }
    }
}

private struct AddVehicleForm: View {
    @Environment(\.dismiss) private var dismiss
    let onSaved: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Выберите модель") {
                    ForEach(GarageModel.allCases, id: \.self) { model in
                        NavigationLink {
                            details(for: model)
                        } label: {
                            HStack(spacing: 14) {
                                GarageModelPhoto(model: model)
                                    .frame(width: 72, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 9))
                                Text(model.title).font(.headline)
                            }.padding(.vertical, 2)
                        }
                    }
                    NavigationLink("Другая модель") { details(for: nil) }
                }.listRowBackground(DMSColor.surface)
            }
            .dmsList().navigationTitle("Новая машина").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
    }

    private func details(for model: GarageModel?) -> some View {
        VehicleDetailsForm(model: model) {
            onSaved()
            dismiss()
        }
    }
}

@MainActor
private final class VehicleDraft: ObservableObject {
    @Published var value: NewVehicle
    @Published var error: String?
    @Published var saving = false

    init(model: GarageModel?) {
        value = NewVehicle(name: model?.title ?? "")
    }
}

private struct VehicleDetailsForm: View {
    private enum Field: Hashable { case name, plate, odometer }
    @FocusState private var field: Field?
    @EnvironmentObject private var store: FleetStore
    @StateObject private var draft: VehicleDraft
    let model: GarageModel?
    let onSaved: () -> Void

    init(model: GarageModel?, onSaved: @escaping () -> Void) {
        self.model = model
        self.onSaved = onSaved
        _draft = StateObject(wrappedValue: VehicleDraft(model: model))
    }

    var body: some View {
        Form {
            Section("Автомобиль") {
                if model == nil {
                    TextField("Марка и модель", text: $draft.value.name)
                        .textInputAutocapitalization(.words)
                        .focused($field, equals: .name).submitLabel(.next).onSubmit { field = .plate }
                }
                TextField("Госномер", text: $draft.value.plate)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .focused($field, equals: .plate).submitLabel(.next).onSubmit { field = .odometer }
            }.listRowBackground(DMSColor.surface)
            Section {
                LabeledContent("Пробег, км") {
                    TextField("0", text: $draft.value.odometer)
                        .multilineTextAlignment(.trailing).keyboardType(.numberPad)
                        .accessibilityLabel("Пробег в километрах")
                        .focused($field, equals: .odometer)
                }
            } footer: {
                Text(store.source == .demo
                     ? "Машина сохранится на этом устройстве в вашем рабочем гараже. После сохранения он откроется автоматически."
                     : "Машина сохранится в гараже на этом устройстве.")
            }.listRowBackground(DMSColor.surface)
            if let error = draft.error { Text(error).foregroundStyle(DMSColor.amber) }
        }
        .disabled(draft.saving)
        .scrollContentBackground(.hidden).background(DMSColor.screen)
        .navigationTitle(model?.title ?? "Другая модель").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(draft.saving)
        .interactiveDismissDisabled(draft.saving)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { field = nil }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Сохранить") { save() }
                    .disabled(draft.saving || store.busy || draft.value.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || draft.value.plate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func save() {
        guard !draft.saving else { return }
        draft.saving = true
        draft.error = nil
        Task {
            defer { draft.saving = false }
            do {
                try await store.addVehicle(draft.value)
                onSaved()
            } catch { draft.error = error.localizedDescription }
        }
    }
}

struct VehicleView: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    let carID: String

    var body: some View {
        let report = store.report
        if let car = report.carsByID[carID] {
            List {
                Section {
                    statusRow(for: car, status: report.status(of: car))
                    LabeledContent("Госномер", value: car.plate)
                    LabeledContent("Пробег", value: "\(car.odometer.formatted()) км")
                }.listRowBackground(DMSColor.surface)
                if let rental = report.activeByCar[carID] {
                    Section("Текущая аренда") {
                        if let renterID = rental.renterId, let renter = report.state.renters?.first(where: { $0.id == renterID }) {
                            LabeledContent("Арендатор", value: renter.name)
                        }
                        LabeledContent("Начало", value: FleetDay.display(rental.start))
                        if let end = rental.plannedEnd, !end.isEmpty {
                            LabeledContent("Возврат по плану", value: FleetDay.display(end))
                        }
                        LabeledContent("Ставка в сутки", value: report.money(Decimal(rental.rate)))
                        RentalPaymentRows(rental: rental)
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
                            ServiceHistoryLink(item: entry, report: report, showCar: false)
                        }
                    }.listRowBackground(DMSColor.surface)
                }
            }
            .dmsList().navigationTitle(car.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !report.archivedCars.contains(where: { $0.id == carID }) {
                    ToolbarItem(placement: .topBarTrailing) {
                        VehicleArchiveButton(car: car, rented: report.activeByCar[carID] != nil) { dismiss() }
                    }
                }
            }
        } else {
            ContentUnavailableView("Автомобиль отсутствует в этих данных", systemImage: "car.side")
        }
    }
    private func statusRow(for car: Car, status: CarStatus) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 5) {
                Text("Статус").font(.subheadline).foregroundStyle(.secondary)
                StatusLabel(status: status)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let model = GarageModel(modelName: car.name) {
                GarageModelPhoto(model: model)
                    .frame(width: 116, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Статус")
        .accessibilityValue(status.rawValue)
    }
}

private struct VehicleArchiveButton: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var action = GarageArchiveAction()
    let car: Car
    let rented: Bool
    let onArchived: () -> Void

    var body: some View {
        Button("Убрать") { action.selected = GarageArchiveKey(car, demo: store.source == .demo) }
            .disabled(store.busy)
            .alert("Убрать \(car.name) из гаража?", isPresented: Binding(get: { action.selected != nil }, set: { if !$0 { action.selected = nil } }), presenting: action.selected) { key in
                Button("Убрать из гаража", role: .destructive) {
                    Task {
                        do {
                            try await store.setArchived(true, key: key)
                            onArchived()
                        } catch { action.failure = error.localizedDescription }
                    }
                }
                Button("Отмена", role: .cancel) {}
            } message: { _ in
                Text(rented
                     ? "Машина исчезнет из гаража и таблицы оплат. Аренда и начисления продолжатся. Машину можно вернуть из архива."
                     : "Машина исчезнет из гаража и таблицы оплат. Оплаты и история ТО сохранятся. Машину можно вернуть из архива.")
            }
            .alert("Не удалось убрать машину", isPresented: Binding(get: { action.failure != nil }, set: { if !$0 { action.failure = nil } })) {
                Button("Закрыть", role: .cancel) {}
            } message: { Text(action.failure ?? "") }
    }
}

struct PaymentTarget: Identifiable {
    let id = UUID()
    let rental: Rental
    let currency: String
    let timezone: String?
    let isDemo: Bool
    var selectedDay: String?
    var suggestedAmount: Int?
    var method = PaymentMethod.transfer
}

@MainActor
private final class PaymentPresentation: ObservableObject {
    @Published var target: PaymentTarget?
    @Published var confirmation: String?
}

struct RentalPaymentRows: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var presentation = PaymentPresentation()
    let rental: Rental

    var body: some View {
        let report = store.report
        LabeledContent("Долг по аренде", value: report.money(report.debtByRental[rental.id] ?? 0))
        Button {
            let settings = report.state.settings
            presentation.confirmation = nil
            presentation.target = PaymentTarget(rental: rental, currency: settings.currency,
                                                timezone: settings.timezone, isDemo: store.source == .demo)
        } label: { Label("Внести оплату", systemImage: "plus.circle") }
        .disabled(store.busy || store.restoring)
        .sheet(item: $presentation.target) { target in
            RentalPaymentForm(target: target) { amount in
                presentation.confirmation = "Сохранена оплата на " + report.money(Decimal(amount))
            }
        }
        if let confirmation = presentation.confirmation {
            Label(confirmation, systemImage: "checkmark.circle").font(.subheadline).foregroundStyle(DMSColor.green)
        }
    }
}

@MainActor
private final class PaymentDraft: ObservableObject {
    @Published var amountText = ""
    @Published var day = Date.now
    @Published var method = PaymentMethod.transfer
    @Published var saving = false
    @Published var errorMessage: String?
}

struct RentalPaymentForm: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var draft: PaymentDraft
    let target: PaymentTarget
    let onSaved: (Int) -> Void

    init(target: PaymentTarget, onSaved: @escaping (Int) -> Void) {
        self.target = target
        self.onSaved = onSaved
        let draft = PaymentDraft()
        draft.method = target.method
        if let key = target.selectedDay, let date = FleetDay.date(key) {
            let parts = FleetDay.calendar().dateComponents([.year, .month, .day], from: date)
            draft.day = min(.now, FleetDay.calendar(in: target.timezone).date(from: parts) ?? .now)
        }
        if let amount = target.suggestedAmount, amount > 0 {
            draft.amountText = (Decimal(amount) / 100).description.replacingOccurrences(of: ".", with: ",")
        }
        _draft = StateObject(wrappedValue: draft)
    }

    var body: some View {
        let report = store.report
        let rental = target.rental
        let balance = report.debtByRental[rental.id] ?? 0
        let amount = RentalPayment.minorUnits(draft.amountText)
        let calendar = FleetDay.calendar(in: target.timezone)
        NavigationStack {
            Form {
                Section {
                    if let car = report.carsByID[rental.carId] {
                        LabeledContent("Автомобиль", value: car.name)
                    }
                    if let id = rental.renterId, let person = report.state.renters?.first(where: { $0.id == id }) {
                        LabeledContent("Арендатор", value: person.name)
                    }
                    LabeledContent("Долг сейчас", value: report.money(balance))
                }.listRowBackground(DMSColor.surface)
                Section("Получено") {
                    HStack(alignment: .firstTextBaseline) {
                        TextField("Сумма", text: $draft.amountText).keyboardType(.decimalPad)
                            .font(.title2.weight(.semibold)).monospacedDigit()
                            .accessibilityLabel("Сумма оплаты")
                        Text(target.currency).foregroundStyle(.secondary)
                    }
                    if !draft.amountText.isEmpty && amount == nil {
                        Text(PaymentError.invalidAmount.localizedDescription).font(.footnote).foregroundStyle(DMSColor.amber)
                    }
                    DatePicker("Дата оплаты", selection: $draft.day, in: ...Date.now, displayedComponents: .date)
                        .environment(\.calendar, calendar).environment(\.timeZone, calendar.timeZone)
                    Picker("Способ оплаты", selection: $draft.method) {
                        ForEach(PaymentMethod.allCases) { method in Text(method.title).tag(method) }
                    }
                }.listRowBackground(DMSColor.surface)
                Section {
                    if let amount {
                        LabeledContent("Долг после оплаты", value: report.money(max(0, balance - Decimal(amount))))
                    }
                    if let errorMessage = draft.errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle").foregroundStyle(DMSColor.amber)
                    }
                } footer: {
                    Text(target.isDemo ? "Пробная оплата сохранится в демоданных." : "Платёж сохранится на этом устройстве.")
                }.listRowBackground(DMSColor.surface)
            }
            .disabled(draft.saving)
            .scrollContentBackground(.hidden).background(DMSColor.screen)
            .navigationTitle("Внести оплату").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(draft.saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { if let amount { save(amount) } }
                        .disabled(amount == nil || draft.saving || store.busy)
                }
            }
        }.interactiveDismissDisabled(draft.saving)
    }

    private func save(_ amount: Int) {
        guard !draft.saving else { return }
        draft.saving = true
        draft.errorMessage = nil
        let payment = RentalPayment(id: target.id, rentalID: target.rental.id, carID: target.rental.carId,
                                    currency: target.currency, isDemo: target.isDemo, amount: amount,
                                    date: FleetDay.key(draft.day, zone: target.timezone), method: draft.method)
        Task { @MainActor in
            do {
                try await store.recordPayment(payment)
                onSaved(amount)
                dismiss()
            } catch { draft.errorMessage = error.localizedDescription }
            draft.saving = false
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
        .padding(.vertical, 5).accessibilityElement(children: .combine)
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

struct PaymentHistoryView: View {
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
        }.dmsList().navigationTitle("История оплат")
    }
}

@MainActor
private final class RepairSheet: ObservableObject {
    @Published var presented = false
}

struct ServiceView: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var repairSheet = RepairSheet()

    var body: some View {
        let report = store.report
        List {
            if !report.serviceDue.isEmpty {
                Section {
                    ForEach(report.serviceDue) { car in
                        NavigationLink { VehicleView(carID: car.id) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(car.name).font(.headline)
                                Text(car.serviceSchedule).font(.subheadline).foregroundStyle(.secondary)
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
                        ServiceHistoryLink(item: item, report: report)
                    }
                }
            }.listRowBackground(DMSColor.surface)
        }.dmsList().navigationTitle("Обслуживание")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { repairSheet.presented = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Добавить ремонт")
            }
        }
        .sheet(isPresented: $repairSheet.presented) {
            RepairForm(settings: store.report.state.settings)
        }
    }
}
