import SwiftUI

private enum ExportSection: String, CaseIterable, Identifiable {
    case cars, renters, rentals, transactions, services, dayRules, reminders, attachments
    var id: Self { self }
    var title: String {
        switch self {
        case .cars: return "Автомобили"
        case .renters: return "Арендаторы"
        case .rentals: return "Аренды"
        case .transactions: return "Финансовые операции"
        case .services: return "Обслуживание"
        case .dayRules: return "Условия по дням аренды"
        case .reminders: return "Напоминания"
        case .attachments: return "Вложения"
        }
    }
}

private struct ExportRow: Identifiable {
    let id: Int
    let fields: [String: Any]
}

private struct ExportIndex {
    let rows: [ExportSection: [ExportRow]]
    let cars: [String: String]
    let renters: [String: String]
    let rentals: [String: String]
    let currency: String

    init(_ snapshot: Envelope, addedCars: [Car], addedPayments: [Transaction], dayEdits: [LocalDayEdit]) {
        let state = snapshot.state
        currency = state.settings.currency
        let carNames = Dictionary(uniqueKeysWithValues: (state.cars + addedCars).map { ($0.id, $0.name) })
        let renterNames = Dictionary(uniqueKeysWithValues: (state.renters ?? []).map { ($0.id, $0.name) })
        cars = carNames
        renters = renterNames
        rentals = Dictionary(uniqueKeysWithValues: state.rentals.map { item in
            let label = [carNames[item.carId], item.renterId.flatMap { renterNames[$0] }, FleetDay.display(item.start)]
                .compactMap { $0 }.joined(separator: " · ")
            return (item.id, label)
        })
        // The viewer also exposes fields introduced by newer versions of the web app.
        let bytes = snapshot.originalJSON ?? (try? JSONEncoder().encode(snapshot)) ?? Data()
        let json = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? Data(bytes.dropFirst(3)) : bytes
        let document = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] ?? [:]
        let stateFields = document["state"] as? [String: Any] ?? [:]
        var groups: [ExportSection: [ExportRow]] = [:]
        for section in ExportSection.allCases {
            let parent = section == .attachments ? document : stateFields
            var rawRows = parent[section.rawValue] as? [[String: Any]] ?? []
            let additions: Data?
            switch section {
            case .cars where !addedCars.isEmpty: additions = try? JSONEncoder().encode(addedCars)
            case .transactions where !addedPayments.isEmpty: additions = try? JSONEncoder().encode(addedPayments)
            default: additions = nil
            }
            if let bytes = additions,
               let extra = (try? JSONSerialization.jsonObject(with: bytes)) as? [[String: Any]] {
                rawRows.append(contentsOf: extra)
            }
            if section == .dayRules {
                for edit in dayEdits {
                    let i = rawRows.firstIndex { $0["rentalId"] as? String == edit.rentalID && $0["date"] as? String == edit.date }
                    if let rule = edit.rule {
                        var record = i.map { rawRows[$0] } ?? [:]
                        record["rentalId"] = rule.rentalId
                        record["date"] = rule.date
                        record["amount"] = rule.amount
                        record["kind"] = rule.kind
                        record["reason"] = rule.reason
                        if let i { rawRows[i] = record } else { rawRows.append(record) }
                    } else if let i { rawRows.remove(at: i) }
                }
            }
            groups[section] = rawRows.enumerated().map { ExportRow(id: $0.offset, fields: $0.element) }
        }
        rows = groups
    }

    static let fields: [(String, String)] = [
        ("name","Название"), ("phone","Телефон"), ("year","Год"), ("plate","Госномер"),
        ("carId","Автомобиль"), ("renterId","Арендатор"), ("rentalId","Аренда"),
        ("type","Тип"), ("category","Категория"), ("kind","Условие"), ("date","Дата"),
        ("start","Начало"), ("plannedEnd","Возврат по плану"), ("end","Возврат"),
        ("rate","Ставка за сутки"), ("openingDebt","Начальный долг"), ("amount","Сумма"),
        ("cost","Стоимость"), ("method","Способ оплаты"), ("odometer","Пробег"),
        ("startKm","Пробег при выдаче"), ("endKm","Пробег при возврате"),
        ("unavailable","Недоступна"), ("nextServiceDate","Следующее ТО"), ("nextServiceKm","Пробег следующего ТО"),
        ("nextDate","Следующая дата"), ("nextKm","Следующий пробег"), ("km","Пробег"),
        ("completedDate","Дата выполнения"), ("reason","Причина"), ("notes","Примечание"),
        ("mime","Формат"), ("size","Размер в байтах"), ("createdAt","Дата добавления"),
        ("recordType","Тип записи"), ("recordId","Связанная запись"), ("id","Идентификатор")
    ]

    func display(_ value: Any, key: String) -> String {
        if let text = value as? String {
            if text.isEmpty { return "—" }
            switch key {
            case "carId": return cars[text] ?? text
            case "renterId": return renters[text] ?? text
            case "rentalId": return rentals[text] ?? text
            case "date","start","end","plannedEnd","nextServiceDate","nextDate","completedDate": return FleetDay.display(text)
            case "type": return ["payment":"Оплата","expense":"Расход","charge":"Начисление","credit":"Скидка"][text] ?? text
            case "kind": return ["off":"Выходной","custom":"Особая сумма"][text] ?? text
            case "method": return PaymentMethod(rawValue: text)?.title ?? text
            default: return text
            }
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "Да" : "Нет" }
            if ["rate","openingDebt","amount","cost"].contains(key) {
                return (number.decimalValue / 100).formatted(.currency(code: currency)
                    .locale(Locale(identifier: "ru_KZ")).precision(.fractionLength(0...2)))
            }
            return number.stringValue
        }
        if value is NSNull { return "—" }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) { return text }
        return String(describing: value)
    }

    func summary(_ row: ExportRow, in section: ExportSection) -> (title: String, detail: String) {
        let f = row.fields
        func values(_ keys: [String]) -> [String] {
            keys.compactMap { key in f[key].map { display($0, key: key) } }.filter { $0 != "—" }
        }
        let keys: (String, [String])
        switch section {
        case .cars: keys = ("name", ["plate"])
        case .renters: keys = ("name", ["phone"])
        case .rentals: keys = ("carId", ["renterId","start"])
        case .transactions: keys = ("amount", ["date","carId","category"])
        case .services: keys = ("type", ["date","carId","cost"])
        case .dayRules: keys = ("date", ["kind","rentalId","amount"])
        case .reminders: keys = ("type", ["carId","date"])
        case .attachments: keys = ("name", ["mime"])
        }
        return (values([keys.0]).first ?? section.title, values(keys.1).joined(separator: " · "))
    }
}

struct ImportRecordsView: View {
    @EnvironmentObject private var store: FleetStore
    var body: some View {
        if let saved = store.saved, store.source != .demo {
            records(saved.snapshot)
        } else {
            ContentUnavailableView("Снимок автопарка отсутствует", systemImage: "doc")
        }
    }

    private func records(_ snapshot: Envelope) -> some View {
        let index = ExportIndex(snapshot, addedCars: store.report.addedCars, addedPayments: store.report.addedPayments, dayEdits: store.report.appliedDayEdits)
        return List {
            Section {
                ForEach(ExportSection.allCases) { section in
                    let rows = index.rows[section] ?? []
                    if rows.isEmpty {
                        LabeledContent(section.title, value: "0")
                    } else {
                        NavigationLink {
                            List(rows) { row in
                                let summary = index.summary(row, in: section)
                                NavigationLink {
                                    List {
                                        if section == .rentals, let id = row.fields["id"] as? String,
                                           let rental = store.report.state.rentals.first(where: { $0.id == id }) {
                                            Section {
                                                RentalPaymentRows(rental: rental)
                                            }.listRowBackground(DMSColor.surface)
                                        }
                                        ForEach(ExportIndex.fields.map(\.0).filter { row.fields[$0] != nil } +
                                                row.fields.keys.filter { key in !ExportIndex.fields.contains { $0.0 == key } }.sorted(), id: \.self) { key in
                                            if let value = row.fields[key] {
                                                VStack(alignment: .leading, spacing: 4) {
                                                    Text(ExportIndex.fields.first { $0.0 == key }?.1 ?? key)
                                                        .font(.caption).foregroundStyle(.secondary)
                                                    Text(index.display(value, key: key)).textSelection(.enabled)
                                                }
                                            }
                                        }.listRowBackground(DMSColor.surface)
                                    }.dmsList().navigationTitle(summary.title).navigationBarTitleDisplayMode(.inline)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(summary.title).font(.headline)
                                        if !summary.detail.isEmpty { Text(summary.detail).font(.subheadline).foregroundStyle(.secondary) }
                                    }
                                }.listRowBackground(DMSColor.surface)
                            }.dmsList().navigationTitle(section.title)
                        } label: { LabeledContent(section.title, value: rows.count.formatted()) }
                    }
                }
            }.listRowBackground(DMSColor.surface)
            Section("Настройки автопарка") {
                LabeledContent("Валюта", value: snapshot.state.settings.currency)
                if let zone = snapshot.state.settings.timezone { LabeledContent("Часовой пояс", value: zone) }
                if let stamp = snapshot.exportedAt { LabeledContent("Время экспорта", value: stamp) }
            }.listRowBackground(DMSColor.surface)
        }.dmsList().navigationTitle("Все записи")
    }
}
