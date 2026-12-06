import SwiftUI
import UniformTypeIdentifiers

private enum CalendarMode: String, CaseIterable {
    case payment = "Оплата", off = "Выходной", custom = "Особая сумма"
}

private struct CalendarSelection: Identifiable {
    let id = UUID()
    let carID, date: String
    let mode: CalendarMode
}

@MainActor
private final class CalendarControls: ObservableObject {
    @Published var month: Date?
    @Published var search = ""
    @Published var carID: String?
    @Published var mode = CalendarMode.payment
    @Published var method = PaymentMethod.transfer
    @Published var selection: CalendarSelection?
    @Published var jump = 0
    @Published var pickMonth = false
    @Published var message: String?
    @Published var undoable: RentalPayment?
    @Published var saving = false
    @Published var export = false
    @Published var pdf: MonthPDF?
}

private func monthName(_ date: Date) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "ru_RU")
    format.timeZone = FleetDay.calendar().timeZone
    format.dateFormat = "LLLL yyyy"
    return format.string(from: date).capitalized
}

struct PaymentsView: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var controls = CalendarControls()
    @Environment(\.dynamicTypeSize) private var typeSize
    @SceneStorage("dms.payments.showTotals") private var showTotals = false
    @ScaledMetric(relativeTo: .footnote) private var rowHeight: CGFloat = 68
    @ScaledMetric(relativeTo: .caption) private var cellWidth: CGFloat = 54
    @ScaledMetric(relativeTo: .caption) private var headerHeight: CGFloat = 48

    private var month: Date { controls.month ?? FleetDay.date(store.report.today)! }

    var body: some View {
        let report = store.report
        let selectedCar = controls.carID.flatMap { id in report.garageCars.first { $0.id == id } }
        let table = PaymentMonth(report: report, month: month, query: controls.search, carID: selectedCar?.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                monthBar
                if let car = selectedCar {
                    Button {
                        controls.carID = nil
                    } label: {
                        Label(car.name + " · " + car.plate, systemImage: "xmark.circle.fill")
                    }
                    .buttonStyle(.bordered).buttonBorderShape(.capsule)
                    .accessibilityLabel("Снять фильтр: " + car.name + ", " + car.plate)
                }
                summary(table)
                controlsBar
                if let message = controls.message {
                    HStack {
                        Text(message).font(.footnote).accessibilityAddTraits(.updatesFrequently)
                        if let receipt = controls.undoable {
                            Spacer()
                            Button("Отменить") { undo(receipt) }.font(.footnote.bold()).disabled(store.busy)
                        }
                    }
                }
                if table.rows.isEmpty {
                    ContentUnavailableView(controls.search.isEmpty ? "Нет автомобилей" : "Ничего не найдено",
                                           systemImage: "car.side")
                } else {
                    grid(table)
                }
            }.padding(.horizontal, 16).padding(.bottom, 24)
        }
        .background(DMSColor.screen)
        .navigationTitle("Оплаты").navigationBarTitleDisplayMode(.inline)
        .searchable(text: $controls.search, prompt: "Машина, номер или арендатор")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                NavigationLink(value: PaymentDestination.history) { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel("История оплат")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        controls.pdf = MonthPDF(table: table, month: month, report: report)
                        controls.export = true
                    } label: { Label("Сохранить PDF за месяц", systemImage: "doc") }.disabled(table.rows.isEmpty)
                    Picker("Автомобиль", selection: Binding(get: { selectedCar?.id }, set: { controls.carID = $0 })) {
                        Text("Все машины").tag(nil as String?)
                        ForEach(report.garageCars) { car in Text(car.name + " · " + car.plate).tag(Optional(car.id)) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Отчёт и фильтр машин")
            }
        }
        .fileExporter(isPresented: $controls.export, document: controls.pdf, contentType: .pdf,
                      defaultFilename: "DMS-оплаты-" + String(table.dates[0].prefix(7))) { result in
            if case .failure(let error) = result, (error as NSError).code != NSUserCancelledError {
                controls.message = error.localizedDescription
            }
        }
        .sheet(isPresented: $controls.pickMonth) { MonthPicker(month: month) { selectMonth($0) } }
        .sheet(item: $controls.selection) { item in
            CalendarDayView(selection: item, method: controls.method)
                .presentationDragIndicator(.visible)
        }
        .onChange(of: report.today) { _, _ in controls.jump += 1 }
        .onChange(of: report.garageCars.map(\.id), initial: true) { _, ids in
            if let selected = controls.carID, !ids.contains(selected) { controls.carID = nil }
            if let day = controls.selection, !ids.contains(day.carID) { controls.selection = nil }
        }
    }

    private func selectMonth(_ value: Date) {
        controls.month = FleetDay.calendar().dateInterval(of: .month, for: value)?.start
        controls.message = nil
        controls.undoable = nil
        controls.jump += 1
    }

    private var monthBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                monthNavigation
                Spacer(minLength: 8)
                todayButton
            }
            VStack(alignment: .leading, spacing: 4) {
                monthNavigation
                todayButton
            }
        }
    }

    private var todayButton: some View {
        Button("Сегодня") { selectMonth(FleetDay.date(store.report.today)!) }
            .buttonStyle(.bordered).buttonBorderShape(.capsule)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
    }

    private var monthNavigation: some View {
        HStack(spacing: 0) {
            Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                .accessibilityLabel("Предыдущий месяц")
            Button { controls.pickMonth = true } label: {
                HStack(spacing: 4) {
                    Text(monthName(month)).font(.headline).fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }.foregroundStyle(.primary)
            Button { shiftMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                .accessibilityLabel("Следующий месяц")
        }
    }

    private func shiftMonth(_ offset: Int) {
        let calendar = FleetDay.calendar()
        if let first = calendar.dateInterval(of: .month, for: month)?.start,
           let next = calendar.date(byAdding: .month, value: offset, to: first) { selectMonth(next) }
    }

    private func summary(_ table: PaymentMonth) -> some View {
        let received = table.rows.reduce(Decimal.zero) { $0 + $1.received }
        return DisclosureGroup(isExpanded: $showTotals) {
            VStack(spacing: 10) {
                Divider()
                LabeledContent("Начислено за месяц", value: store.report.money(table.rows.reduce(0) { $0 + $1.charged }))
                LabeledContent("Долг на сегодня", value: store.report.money(table.rows.reduce(0) { $0 + $1.debt }))
            }
            .font(.subheadline).monospacedDigit()
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Text("Получено").font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(store.report.money(received)).font(.headline).monospacedDigit().fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Получено").font(.subheadline).foregroundStyle(.secondary)
                    Text(store.report.money(received)).font(.headline).monospacedDigit()
                }
            }.foregroundStyle(.primary)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var controlsBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            if typeSize.isAccessibilitySize {
                modePicker.pickerStyle(.menu)
            } else {
                modePicker.pickerStyle(.segmented)
            }
            if controls.mode == .payment {
                HStack {
                    Text("«+» — оплата по ставке").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Picker("Способ оплаты", selection: $controls.method) {
                        ForEach(PaymentMethod.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.menu).labelsHidden()
                    .accessibilityLabel("Способ быстрой оплаты")
                }
            } else {
                Text(controls.mode == .off ? "Выберите день для выходного" : "Выберите день для особой ставки")
                    .font(.footnote).foregroundStyle(.secondary).frame(minHeight: 36)
            }
        }
    }

    private var modePicker: some View {
        Picker("Что отметить", selection: $controls.mode) {
            ForEach(CalendarMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private func grid(_ table: PaymentMonth) -> some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Автомобиль").font(.caption.bold()).padding(.leading, 8).frame(height: headerHeight)
                ForEach(table.rows) { row in
                    NavigationLink(value: PaymentDestination.vehicle(row.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.car.name).font(.footnote.weight(.semibold)).lineLimit(2)
                            Text(row.car.plate).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(row.rentals.count > 1 ? "Аренд: \(row.rentals.count)" :
                                    (row.rentals.first?.renterId.flatMap { table.names[$0] } ?? "Без арендатора"))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }.padding(.horizontal, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain).frame(height: rowHeight)
                    .overlay(alignment: .top) { Divider() }
                }
            }.frame(width: min(148, cellWidth * 2.45), alignment: .leading)
            Divider()
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(Array(table.dates.enumerated()), id: \.element) { index, date in
                            let today = date == store.report.today
                            VStack(spacing: 0) {
                                dateHeader(date, today: today)
                                ForEach(table.rows) { row in
                                    let day = row.days[index]
                                    cell(row.car, day: day)
                                        .frame(width: cellWidth, height: rowHeight)
                                        .overlay(alignment: .top) { Divider() }
                                }
                            }.background(today ? DMSColor.tint : Color.clear).id(date)
                        }
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Итого за месяц").font(.caption.bold()).frame(height: headerHeight)
                            ForEach(table.rows) { row in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(store.report.money(row.received)).foregroundStyle(DMSColor.green)
                                    Text("из " + store.report.money(row.charged)).foregroundStyle(.secondary)
                                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: rowHeight).overlay(alignment: .top) { Divider() }
                            }
                        }.padding(.horizontal, 8)
                    }
                }
                .onAppear { scroll(proxy, dates: table.dates) }
                .onChange(of: controls.jump) { _, _ in scroll(proxy, dates: table.dates) }
            }
        }.background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func scroll(_ proxy: ScrollViewProxy, dates: [String]) {
        let target = dates.contains(store.report.today) ? store.report.today : dates[0]
        proxy.scrollTo(target, anchor: .leading)
    }

    private func dateHeader(_ key: String, today: Bool) -> some View {
        let date = FleetDay.date(key)!
        let weekday = FleetDay.calendar().component(.weekday, from: date)
        return VStack(spacing: 1) {
            Text(String(Int(key.suffix(2))!)).font(.subheadline.weight(.semibold))
                .foregroundStyle(today ? Color.white : .primary)
                .frame(minWidth: 26, minHeight: 26)
                .background(today ? DMSColor.accent : Color.clear, in: Circle())
            Text(["вс", "пн", "вт", "ср", "чт", "пт", "сб"][weekday - 1]).font(.caption2)
        }.foregroundStyle(today ? DMSColor.accent : (weekday == 1 || weekday == 7 ? DMSColor.amber : .primary))
            .frame(width: cellWidth, height: headerHeight)
            .accessibilityLabel((today ? "Сегодня, " : "") + FleetDay.display(key))
    }

    private func cell(_ car: Car, day: PaymentDay) -> some View {
        let hasMoney = !day.payments.isEmpty
        let off = day.rules.values.contains { $0.kind == "off" }
        let custom = day.rules.values.contains { $0.kind == "custom" }
        let enabled = !day.choices.isEmpty || hasMoney
        let symbol = off ? "cup.and.saucer.fill" : custom ? "percent" : hasMoney ?
            (day.hasShortfall ? "circle.lefthalf.filled" : "checkmark.circle.fill") : enabled ? "plus" : "minus"
        let tint: Color = off ? DMSColor.accent : custom ? .purple : hasMoney ?
            (day.hasShortfall ? DMSColor.amber : DMSColor.green) : enabled ? DMSColor.accent : .secondary
        let status = off ? "Выходной" : custom ? "Особая ставка" : hasMoney ?
            (day.hasShortfall ? "Частичная оплата" : "Оплачено") : enabled ? "Без оплаты" : "Нет начисления"
        return Button {
            activate(car, day: day)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: enabled ? 17 : 10, weight: .semibold))
                if hasMoney || off || custom {
                    Text(shortAmount(hasMoney ? day.received : day.charged))
                        .font(.caption2.monospacedDigit()).minimumScaleFactor(0.65).lineLimit(1)
                }
            }.foregroundStyle(tint).padding(.horizontal, 2)
                .frame(width: cellWidth - 3, height: max(44, rowHeight - 12))
                .background(hasMoney || off || custom ? tint.opacity(0.10) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .disabled(!enabled || day.id > store.report.today || controls.saving || store.busy)
            .accessibilityLabel([car.name, car.plate, FleetDay.display(day.id), status,
                                 "Получено " + store.report.money(day.received)].joined(separator: ", "))
            .accessibilityHint(day.quickRental != nil && controls.mode == .payment
                               ? "Записать оплату по суточной ставке" : enabled ? "Открыть день" : "")
            .contextMenu {
                if enabled { Button("Открыть день") { open(car, day, mode: .payment) } }
            }
    }

    private func open(_ car: Car, _ day: PaymentDay, mode: CalendarMode) {
        controls.selection = CalendarSelection(carID: car.id, date: day.id, mode: mode)
    }

    private func undo(_ receipt: RentalPayment) {
        Task {
            do {
                try await store.undoQuickPayment(receipt)
                controls.message = "Отметка оплаты отменена"
                controls.undoable = nil
            } catch { controls.message = error.localizedDescription }
        }
    }

    private func activate(_ car: Car, day: PaymentDay) {
        guard !controls.saving else { return }
        guard controls.mode == .payment, let rental = day.quickRental else {
            open(car, day, mode: controls.mode)
            return
        }
        controls.saving = true
        let settings = store.report.state.settings
        let receipt = RentalPayment(id: UUID(), rentalID: rental.id, carID: car.id,
                                    currency: settings.currency, isDemo: store.source == .demo,
                                    amount: rental.rate, date: day.id, method: controls.method)
        Task {
            defer { controls.saving = false }
            do {
                try await store.recordPayment(receipt, quick: true)
                controls.undoable = receipt
                controls.message = "Записано " + store.report.money(Decimal(receipt.amount)) + " · " + car.plate + " · " + FleetDay.display(day.id)
            } catch { controls.message = error.localizedDescription }
        }
    }
}

private func shortAmount(_ minor: Decimal) -> String {
    (minor / 100).formatted(.number.locale(Locale(identifier: "ru_RU")).precision(.fractionLength(0...2)))
}

@MainActor
private final class MonthChoice: ObservableObject {
    @Published var year: Int
    init(_ date: Date) { year = FleetDay.calendar().component(.year, from: date) }
}

private struct MonthPicker: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var choice: MonthChoice
    let month: Date
    let select: (Date) -> Void
    init(month: Date, select: @escaping (Date) -> Void) {
        self.month = month
        self.select = select
        _choice = StateObject(wrappedValue: MonthChoice(month))
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Button { choice.year -= 1 } label: { Image(systemName: "chevron.left").frame(width: 44, height: 44) }
                        .accessibilityLabel("Предыдущий год").disabled(choice.year <= 1)
                    Text(String(choice.year)).font(.headline)
                    Button { choice.year += 1 } label: { Image(systemName: "chevron.right").frame(width: 44, height: 44) }
                        .accessibilityLabel("Следующий год").disabled(choice.year >= 9999)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3)) {
                    ForEach(1...12, id: \.self) { number in
                        let date = FleetDay.calendar().date(from: DateComponents(year: choice.year, month: number, day: 1))!
                        let current = FleetDay.calendar().isDate(date, equalTo: month, toGranularity: .month)
                        Button { select(date); dismiss() } label: {
                            Text(String(monthName(date).split(separator: " ")[0]))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .background(current ? DMSColor.tint : .clear, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }.padding().navigationTitle("Выбрать месяц").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }.presentationDetents([.medium, .large])
    }
}

@MainActor
private final class DayChoices: ObservableObject {
    @Published var rentalID: String?
    @Published var target: PaymentTarget?
    @Published var message: String?
}

private struct CalendarDayView: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var choices = DayChoices()
    let selection: CalendarSelection
    let method: PaymentMethod

    var body: some View {
        let report = store.report
        let table = PaymentMonth(report: report, month: FleetDay.date(selection.date)!, carID: selection.carID)
        NavigationStack {
            Form {
                if let row = table.rows.first, let day = row.days.first(where: { $0.id == selection.date }) {
                    Section {
                        LabeledContent("Автомобиль", value: row.car.name + " · " + row.car.plate)
                        LabeledContent("Получено за день", value: report.money(day.received))
                    }
                    let rental = day.choices.first { $0.id == choices.rentalID } ?? (day.choices.count == 1 ? day.choices[0] : nil)
                    if day.choices.count > 1 {
                        Section("Выберите аренду") {
                            ForEach(day.choices) { item in
                                Button {
                                    choices.rentalID = item.id
                                    choices.message = nil
                                } label: {
                                    HStack {
                                        VStack(alignment: .leading) {
                                            Text(item.renterId.flatMap { table.names[$0] } ?? "Без имени")
                                            Text(period(item)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        if item.id == rental?.id { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                    if let rental {
                        Section("Аренда") {
                            if let name = rental.renterId.flatMap({ table.names[$0] }) { LabeledContent("Арендатор", value: name) }
                            Text(period(rental)).font(.subheadline).foregroundStyle(.secondary)
                            if rental.covers(day.id) {
                                LabeledContent("Ставка за день", value: report.money(Decimal(day.rate(for: rental))))
                            }
                            if let rule = day.rules[rental.id] {
                                LabeledContent("Условие", value: DayCondition(rawValue: rule.kind ?? "")?.title ?? "Особая сумма")
                                if let reason = rule.reason, !reason.isEmpty { Text(reason).font(.subheadline) }
                            }
                            Button {
                                let settings = report.state.settings
                                let paid = day.payments.filter { $0.rentalId == rental.id }.reduce(Decimal.zero) { $0 + Decimal($1.amount) }
                                let left = max(0, Decimal(day.rate(for: rental)) - paid)
                                choices.target = PaymentTarget(rental: rental, currency: settings.currency, timezone: settings.timezone,
                                                               isDemo: store.source == .demo, selectedDay: day.id,
                                                               suggestedAmount: rental.covers(day.id) ? NSDecimalNumber(decimal: left).intValue : nil,
                                                               method: method)
                            } label: { Label("Внести оплату", systemImage: "plus.circle") }
                        }
                        if rental.covers(day.id) {
                            DayConditionEditor(rental: rental, date: day.id, rule: day.rules[rental.id], mode: selection.mode,
                                               currency: report.state.settings.currency, isDemo: store.source == .demo) {
                                choices.message = "Условие дня сохранено"
                            }.id(rental.id)
                        }
                    }
                    let receipts = day.payments.filter { rental == nil || $0.rentalId == rental?.id || $0.rentalId == nil }
                    if !receipts.isEmpty {
                        Section("Платежи") {
                            ForEach(receipts) { entry in
                                VStack(alignment: .leading, spacing: 4) {
                                    LabeledContent(entry.method.flatMap { PaymentMethod(rawValue: $0)?.title ?? $0 } ?? "Оплата",
                                                   value: report.money(Decimal(entry.amount)))
                                    if let note = entry.notes, !note.isEmpty { Text(note).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                    if let message = choices.message { Text(message).foregroundStyle(DMSColor.green) }
                } else { Text("Данные за этот день изменились.") }
            }.scrollContentBackground(.hidden).background(DMSColor.screen)
                .navigationTitle(FleetDay.display(selection.date)).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }.sheet(item: $choices.target) { target in
            RentalPaymentForm(target: target) { amount in choices.message = "Записано " + store.report.money(Decimal(amount)) }
        }
    }
    private func period(_ rental: Rental) -> String {
        FleetDay.display(rental.start) + " — " + (rental.end.isEmpty ? "по сегодня" : FleetDay.display(rental.end))
    }
}

@MainActor
private final class RuleDraft: ObservableObject {
    @Published var condition: DayCondition
    @Published var amount: String
    @Published var reason: String
    @Published var expanded: Bool
    @Published var error: String?
    init(rule: DayRule?, mode: CalendarMode, rate: Int) {
        condition = mode == .payment ? (DayCondition(rawValue: rule?.kind ?? "") ?? .regular) : (mode == .off ? .off : .custom)
        amount = shortAmount(Decimal(rule.flatMap { $0.kind == "custom" ? $0.amount : nil } ?? rate))
        reason = rule?.reason ?? ""
        expanded = mode != .payment
    }
    var minor: Int? {
        switch condition {
        case .regular, .off: return 0
        case .custom:
            let value = amount.trimmingCharacters(in: .whitespacesAndNewlines)
            if ["0", "0,0", "0.0", "0,00", "0.00"].contains(value) { return 0 }
            return RentalPayment.minorUnits(value)
        }
    }
}

private struct DayConditionEditor: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var draft: RuleDraft
    let rental: Rental
    let date, currency: String
    let isDemo: Bool
    let saved: () -> Void
    init(rental: Rental, date: String, rule: DayRule?, mode: CalendarMode, currency: String, isDemo: Bool, saved: @escaping () -> Void) {
        self.rental = rental
        self.date = date
        self.currency = currency
        self.isDemo = isDemo
        self.saved = saved
        _draft = StateObject(wrappedValue: RuleDraft(rule: rule, mode: mode, rate: rental.rate))
    }
    var body: some View {
        Section {
            DisclosureGroup("Изменить условие дня", isExpanded: $draft.expanded) {
                Picker("Начисление", selection: $draft.condition) {
                    ForEach(DayCondition.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if draft.condition == .custom {
                    TextField("Сумма за день, " + currency, text: $draft.amount).keyboardType(.decimalPad)
                }
                if draft.condition != .regular { TextField("Причина (по желанию)", text: $draft.reason, axis: .vertical) }
                Button("Сохранить условие") {
                    guard let amount = draft.minor else { return }
                    let edit = LocalDayEdit(rentalID: rental.id, carID: rental.carId, currency: currency, date: date,
                                            isDemo: isDemo, condition: draft.condition, amount: amount,
                                            reason: draft.reason.trimmingCharacters(in: .whitespacesAndNewlines))
                    Task {
                        do {
                            try await store.saveDay(edit)
                            draft.expanded = false
                            draft.error = nil
                            saved()
                        } catch { draft.error = error.localizedDescription }
                    }
                }.disabled(draft.minor == nil || store.busy)
                if let error = draft.error { Text(error).foregroundStyle(DMSColor.amber) }
            }
        } footer: {
            if draft.expanded { Text("Условие меняет начисление за этот день. Полученные платежи учитываются отдельно.") }
        }
    }
}

private struct MonthPDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let bytes: Data
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        bytes = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
    @MainActor init(table: PaymentMonth, month: Date, report: FleetReport) {
        let bounds = CGRect(x: 0, y: 0, width: 842, height: 595)
        bytes = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            let width: CGFloat = 164
            func write(_ text: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                       size: CGFloat = 10, bold: Bool = false) {
                let font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
                (text as NSString).draw(in: CGRect(x: x, y: y, width: w, height: h),
                                        withAttributes: [.font: font, .foregroundColor: UIColor.black])
            }
            for startCar in stride(from: 0, to: table.rows.count, by: 4) {
                let cars = table.rows.dropFirst(startCar).prefix(4)
                for startDay in stride(from: 0, to: table.dates.count, by: 16) {
                    context.beginPage()
                    write("DMS · Оплаты · " + monthName(month), 24, 20, 780, 30, size: 20, bold: true)
                    write("Суммы в " + report.state.settings.currency + "  ·  в ячейке: получено / начислено", 24, 52, 780, 20)
                    write("День", 24, 83, 72, 30, bold: true)
                    for (column, row) in cars.enumerated() {
                        let x = 100 + CGFloat(column) * width
                        write(row.car.name + "\n" + row.car.plate, x, 78, width - 8, 36, bold: true)
                    }
                    for (offset, date) in table.dates.dropFirst(startDay).prefix(16).enumerated() {
                        let y = 120 + CGFloat(offset) * 24
                        let line = CGRect(x: 24, y: y - 3, width: 790, height: 0.5)
                        context.cgContext.setFillColor(UIColor.lightGray.cgColor)
                        context.cgContext.fill(line)
                        write(FleetDay.display(date), 24, y, 75, 22, size: 9)
                        for (column, row) in cars.enumerated() {
                            let day = row.days[startDay + offset]
                            var value = day.choices.isEmpty && day.payments.isEmpty ? "—" :
                                shortAmount(day.received) + " / " + shortAmount(day.charged)
                            if day.rules.values.contains(where: { $0.kind == "off" }) { value += " · выходной" }
                            if day.rules.values.contains(where: { $0.kind == "custom" }) { value += " · особая" }
                            write(value, 100 + CGFloat(column) * width, y, width - 6, 22, size: 9)
                        }
                    }
                    write("Итого\nза месяц", 24, 520, 72, 35, bold: true)
                    for (column, row) in cars.enumerated() {
                        write(shortAmount(row.received) + " / " + shortAmount(row.charged),
                              100 + CGFloat(column) * width, 520, width - 8, 44, bold: true)
                    }
                }
            }
        }
    }
}
