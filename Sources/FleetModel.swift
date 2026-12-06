import Foundation

// The web app stores every monetary amount in hundredths of the selected currency.
struct Car: Codable, Identifiable {
    let id, name, plate: String
    var odometer: Int
    var unavailable: Bool
    var nextServiceDate: String?
    var nextServiceKm: Int?
    var year: String?
    var notes: String?
}

extension Car {
    var plateKey: String {
        plate.uppercased().components(separatedBy: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-"))).joined()
    }
}

enum GarageModel: String, CaseIterable {
    case damas = "GarageDamas"
    case labo = "GarageLabo"
    case fawT80 = "GarageFAWT80"

    var title: String {
        switch self {
        case .damas: return "Damas"
        case .labo: return "Labo"
        case .fawT80: return "FAW T80"
        }
    }

    init?(modelName: String) {
        for word in modelName.lowercased().split(whereSeparator: { !$0.isLetter }) {
            switch word {
            case "damas", "дамас": self = .damas; return
            case "labo", "лабо": self = .labo; return
            default: continue
            }
        }
        if modelName.range(of: #"(?i)\b(?:faw|фав|фау)[\s\p{Pd}_]*[tт][\s\p{Pd}_]*80\b"#, options: .regularExpression) != nil {
            self = .fawT80
            return
        }
        return nil
    }
}

struct GarageArchiveKey: Codable, Hashable {
    let carID: String
    let plate: String
    let demo: Bool

    init(_ car: Car, demo: Bool) {
        carID = car.id
        plate = car.plateKey
        self.demo = demo
    }
}

enum GarageError: LocalizedError {
    case missingName, invalidPlate, invalidOdometer, duplicatePlate, changedVehicle

    var errorDescription: String? {
        switch self {
        case .missingName: return "Введите марку и модель автомобиля."
        case .invalidPlate: return "Введите госномер автомобиля."
        case .invalidOdometer: return "Пробег должен быть целым числом от 0 до 10 000 000 км."
        case .changedVehicle: return "Автопарк изменился. Откройте карточку машины ещё раз."
        case .duplicatePlate: return "Автомобиль с таким госномером уже есть в гараже."
        }
    }
}

struct NewVehicle {
    var id = UUID()
    var name = ""
    var plate = ""
    var odometer = ""

    func car() throws -> Car {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let plate = plate.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !name.isEmpty && name.count <= 2000 else { throw GarageError.missingName }
        guard plate.rangeOfCharacter(from: .alphanumerics) != nil && plate.count <= 2000 else { throw GarageError.invalidPlate }
        let digits = odometer.components(separatedBy: .whitespacesAndNewlines).joined()
        guard digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let km = Int(digits.isEmpty ? "0" : digits), (0...10_000_000).contains(km)
        else { throw GarageError.invalidOdometer }
        return Car(id: id.uuidString.lowercased(), name: name, plate: plate, odometer: km, unavailable: false,
                   nextServiceDate: "", nextServiceKm: 0, year: "", notes: "")
    }
}

struct Renter: Codable, Identifiable {
    let id, name: String
    var phone: String?
    var notes: String?
}

struct Rental: Codable, Identifiable {
    let id, carId, start: String
    var end: String
    let rate: Int
    var openingDebt: Int?
    var plannedEnd: String?
    var renterId: String?
    var startKm: Int?
    var endKm: Int?
    var notes: String?
}

struct Transaction: Codable, Identifiable, Equatable {
    let id, type, date, category: String
    let amount: Int
    var carId: String?
    var rentalId: String?
    var method: String?
    var notes: String?
}

enum PaymentMethod: String, Codable, CaseIterable, Identifiable {
    case transfer, cash, card, other
    var id: Self { self }
    var title: String {
        switch self {
        case .transfer: return "Перевод"
        case .cash: return "Наличные"
        case .card: return "Карта"
        case .other: return "Другое"
        }
    }
}

struct RentalPayment: Identifiable, Codable, Equatable {
    let id: UUID
    let rentalID, carID, currency: String
    let isDemo: Bool
    let amount: Int
    let date: String
    let method: PaymentMethod

    // The original web export accepts up to this many hundredths of the fleet currency.
    static let maximumAmount = 100_000_000_000

    static func minorUnits(_ input: String, allowingZero: Bool = false) -> Int? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{202f}", with: " ")
            .replacingOccurrences(of: ",", with: ".")
        let format = #"^(?:[0-9]+|[0-9]{1,3}(?: [0-9]{3})+)(?:\.[0-9]{1,2})?\z"#
        guard text.range(of: format, options: .regularExpression) != nil else { return nil }
        let parts = text.replacingOccurrences(of: " ", with: "").split(separator: ".")
        guard let whole = Int(parts[0]), whole <= maximumAmount / 100 else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        let cents = Int(fraction.padding(toLength: 2, withPad: "0", startingAt: 0)) ?? 0
        let minor = whole * 100 + cents
        return ((allowingZero ? 0 : 1)...maximumAmount).contains(minor) ? minor : nil
    }

    var transaction: Transaction {
        Transaction(id: id.uuidString.lowercased(), type: "payment", date: date, category: "Оплата аренды",
                    amount: amount, carId: carID, rentalId: rentalID, method: method.rawValue, notes: "")
    }

    func belongs(to rental: Rental?, currency: String, isDemo: Bool) -> Bool {
        self.currency == currency && self.isDemo == isDemo && rental?.id == rentalID && rental?.carId == carID
    }
}

struct Service: Codable, Identifiable, Equatable {
    let id, carId, date, type: String
    let cost: Int
    var odometer: Int?
    var nextDate: String?
    var nextKm: Int?
    var notes: String?
    var mechanicPhone: String?
}

enum RepairError: LocalizedError {
    case vehicle, work, cost, mileage, phone, date, conflict

    var errorDescription: String? {
        switch self {
        case .vehicle: return "Выберите машину из текущего гаража."
        case .work: return "Опишите выполненные работы."
        case .cost: return "Укажите стоимость с точностью до двух знаков. Для бесплатного ремонта введите 0."
        case .mileage: return "Введите пробег при ремонте в целых километрах от 0 до 10 000 000."
        case .phone: return "Проверьте номер телефона мастера."
        case .date: return "Выберите сегодняшнюю или прошедшую дату ремонта."
        case .conflict: return "Данные изменились. Откройте форму ремонта заново."
        }
    }
}

struct LocalRepair: Codable, Equatable {
    let car: GarageArchiveKey
    let currency: String
    let service: Service
}

func validContactPhone(_ value: String) -> Bool {
    value.isEmpty || ((7...15).contains(value.filter(\.isNumber).count)
        && value.allSatisfy { ($0.isASCII && $0.isNumber) || "+()-".contains($0) || $0.isWhitespace })
}

struct NewRepair {
    let id = UUID()
    var car: GarageArchiveKey?
    var date = Date.now
    var work = ""
    var cost = ""
    var mileage = ""
    var phone = ""

    func record(currency: String, zone: String?, now: Date = .now) throws -> LocalRepair {
        guard let car else { throw RepairError.vehicle }
        let description = work.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { throw RepairError.work }
        guard let amount = RentalPayment.minorUnits(cost, allowingZero: true) else { throw RepairError.cost }
        let digits = mileage.filter { !$0.isWhitespace }
        guard !digits.isEmpty, digits.allSatisfy({ $0.isASCII && $0.isNumber }), let km = Int(digits),
              (0...10_000_000).contains(km) else { throw RepairError.mileage }
        let contact = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validContactPhone(contact) else { throw RepairError.phone }
        let day = FleetDay.key(date, zone: zone)
        guard day <= FleetDay.key(now, zone: zone) else { throw RepairError.date }
        let service = Service(id: id.uuidString.lowercased(), carId: car.carID, date: day, type: description,
                              cost: amount, odometer: km, mechanicPhone: contact.isEmpty ? nil : contact)
        return LocalRepair(car: car, currency: currency, service: service)
    }
}

struct DayRule: Codable {
    let rentalId, date: String
    let amount: Int
    var kind: String?
    var reason: String?
}

struct Reminder: Codable, Identifiable {
    let id, carId, type: String
    var date: String?
    var km: Int?
    var notes: String?
    var completedDate: String?
}

struct AttachmentInfo: Codable, Identifiable {
    let id, name: String
    var mime: String?
    var size: Int?
    var carId: String?
    var recordId: String?
    var recordType: String?
    var createdAt: String?
}

struct Settings: Codable {
    let currency: String
    var timezone: String?
}

struct FleetState: Codable {
    let settings: Settings
    var cars: [Car]
    var rentals: [Rental]
    var transactions: [Transaction]
    var services: [Service]
    var dayRules: [DayRule]?
    var renters: [Renter]?
    var reminders: [Reminder]?
}

struct Envelope: Codable {
    var version: Int?
    let state: FleetState
    var exportedAt: String?
    var attachments: [AttachmentInfo]?
    // Imported bytes retain unrecognised fields, date spelling and monetary precision.
    private(set) var originalJSON: Data? = nil

    private enum CodingKeys: String, CodingKey { case version, state, exportedAt, attachments }

    static func read(_ bytes: Data) throws -> Self {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let json = bytes.starts(with: bom) ? Data(bytes.dropFirst(3)) : bytes
        var snapshot = try JSONDecoder().decode(Self.self, from: json)
        let state = snapshot.state
        func unique<T: Identifiable>(_ items: [T]) -> Bool {
            Set(items.map(\.id)).count == items.count
        }
        guard unique(state.cars), unique(state.rentals), unique(state.transactions),
              unique(state.services), unique(state.renters ?? []), unique(state.reminders ?? []),
              unique(snapshot.attachments ?? []) else { throw FleetError.duplicateIDs }
        snapshot.originalJSON = bytes
        return snapshot
    }
}

enum FleetError: LocalizedError {
    case duplicateIDs, invalidAddress, accessDenied, wrongFormat, http(Int)

    var errorDescription: String? {
        switch self {
        case .duplicateIDs: return "В данных есть записи с одинаковым идентификатором."
        case .invalidAddress: return "Введите HTTPS-адрес сайта без логина, пароля и параметров."
        case .accessDenied: return "Сервер требует вход. Можно открыть JSON-экспорт из веб-версии."
        case .wrongFormat: return "Не удалось прочитать данные. Выберите JSON-экспорт автопарка."
        case .http(let code): return "Сервер вернул ошибку HTTP \(code)."
        }
    }
}

enum FleetDay {
    static func calendar(in zone: String? = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? TimeZone(identifier: "Asia/Almaty")!
        return calendar
    }

    static func key(_ date: Date, zone: String?) -> String {
        let parts = calendar(in: zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    static func date(_ key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard key.count == 10, parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              let value = calendar().date(from: DateComponents(year: year, month: month, day: day)),
              self.key(value, zone: "UTC") == key else { return nil }
        return value
    }

    static func display(_ key: String) -> String {
        guard let value = date(key) else { return key }
        var style = Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "ru_RU"))
        style.timeZone = calendar().timeZone
        return value.formatted(style)
    }
}

enum CarStatus: String, CaseIterable, Identifiable {
    case rented = "В аренде"
    case available = "Свободна"
    case unavailable = "Недоступна"
    var id: Self { self }
}

struct FleetReport {
    let state: FleetState
    let today: String
    let carsByID: [String: Car]
    let activeByCar: [String: Rental]
    let payments: [Transaction]
    let appliedDayEdits: [LocalDayEdit]
    let garageCars: [Car]
    let archivedCars: [Car]
    let addedCars: [Car]
    let addedPayments: [Transaction]
    let handoverTransactions: [Transaction]
    let services: [Service]
    let balanceByRental: [String: Decimal]
    let debtByRental: [String: Decimal]
    let totalDebt: Decimal
    let receipts: Decimal
    let monthReceipts: Decimal
    let serviceDue: [Car]

    init(_ imported: FleetState, now: Date = .now, localPayments: [RentalPayment] = [], dayEdits: [LocalDayEdit] = [], deviceCars: [Car] = [], isDemo: Bool = false, archive: Set<GarageArchiveKey> = [], handovers: [RentalHandover] = [], repairs: [LocalRepair] = []) {
        var state = imported
        var seenCarIDs = Set(imported.cars.map(\.id))
        var seenPlates = Set(imported.cars.map(\.plateKey))
        addedCars = isDemo ? [] : deviceCars.filter { car in
            guard !seenCarIDs.contains(car.id), !seenPlates.contains(car.plateKey) else { return false }
            seenCarIDs.insert(car.id)
            seenPlates.insert(car.plateKey)
            return true
        }
        state.cars.append(contentsOf: addedCars)
        let fleetKeys = Set(state.cars.map { GarageArchiveKey($0, demo: isDemo) })
        var serviceIDs = Set(state.services.map(\.id))
        for repair in repairs where repair.currency == state.settings.currency && fleetKeys.contains(repair.car) {
            if serviceIDs.insert(repair.service.id).inserted { state.services.append(repair.service) }
        }
        let originalCount = state.transactions.count
        for event in handovers { event.apply(to: &state, demo: isDemo) }
        handoverTransactions = Array(state.transactions.dropFirst(originalCount))
        let rentals = Dictionary(state.rentals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var knownIDs = Set(state.transactions.map(\.id))
        let additions = localPayments.compactMap { payment -> Transaction? in
            guard payment.belongs(to: rentals[payment.rentalID], currency: imported.settings.currency, isDemo: isDemo)
            else { return nil }
            let entry = payment.transaction
            return knownIDs.insert(entry.id).inserted ? entry : nil
        }
        addedPayments = additions
        archivedCars = state.cars.filter { archive.contains(GarageArchiveKey($0, demo: isDemo)) }
        let archivedIDs = Set(archivedCars.map(\.id))
        garageCars = state.cars.filter { !archivedIDs.contains($0.id) }
        appliedDayEdits = dayEdits.filter { edit in
            guard let rental = rentals[edit.rentalID] else { return false }
            return edit.currency == imported.settings.currency && edit.isDemo == isDemo
                && rental.carId == edit.carID && rental.covers(edit.date)
        }
        if !appliedDayEdits.isEmpty {
            let edited = Set(appliedDayEdits.map(\.key))
            state.dayRules = (state.dayRules ?? []).filter { !edited.contains(RentalDayKey(rentalID: $0.rentalId, date: $0.date)) }
                + appliedDayEdits.compactMap(\.rule)
        }
        state.transactions.append(contentsOf: additions)
        self.state = state
        let today = FleetDay.key(now, zone: state.settings.timezone)
        self.today = today
        let cars = Dictionary(state.cars.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        carsByID = cars
        let active = state.rentals.filter { cars[$0.carId] != nil && $0.start <= today && ($0.end.isEmpty || $0.end > today) }
        activeByCar = Dictionary(active.map { ($0.carId, $0) }, uniquingKeysWith: { first, _ in first })
        let booked = state.transactions.filter { $0.date <= today }
        let localOrder = Dictionary(uniqueKeysWithValues: additions.enumerated().map { ($0.element.id, $0.offset) })
        payments = booked.filter { $0.type == "payment" }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            let left = localOrder[$0.id] ?? -1, right = localOrder[$1.id] ?? -1
            return left == right ? $0.id < $1.id : left > right
        }
        receipts = payments.reduce(Decimal.zero) { $0 + Decimal($1.amount) }
        monthReceipts = payments.filter { $0.date.prefix(7) == today.prefix(7) }
            .reduce(Decimal.zero) { $0 + Decimal($1.amount) }
        services = state.services.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }

        let rules = Dictionary(grouping: state.dayRules ?? [], by: \.rentalId)
        var balances = [String: Decimal]()
        for rental in state.rentals where rental.start <= today {
            let last = rental.end.isEmpty ? today : min(rental.end, today)
            guard let startDate = FleetDay.date(rental.start), let endDate = FleetDay.date(last),
                  startDate <= endDate else { continue }
            let days = (FleetDay.calendar().dateComponents([.day], from: startDate, to: endDate).day ?? 0) + 1
            var balance = Decimal(days) * Decimal(rental.rate) + Decimal(rental.openingDebt ?? 0)
            for rule in rules[rental.id, default: []] where rule.date >= rental.start && rule.date <= last {
                balance += Decimal(rule.amount) - Decimal(rental.rate)
            }
            balances[rental.id] = balance
        }
        for entry in booked {
            guard let id = entry.rentalId, var balance = balances[id] else { continue }
            switch entry.type {
            case "payment", "credit": balance -= Decimal(entry.amount)
            case "charge": balance += Decimal(entry.amount)
            default: continue
            }
            balances[id] = balance
        }
        balanceByRental = balances
        debtByRental = balances.mapValues { max(0, $0) }
        totalDebt = debtByRental.values.reduce(Decimal.zero, +)

        let week = FleetDay.calendar(in: state.settings.timezone).date(byAdding: .day, value: 7, to: now) ?? now
        let cutoff = FleetDay.key(week, zone: state.settings.timezone)
        serviceDue = state.cars.filter { car in
            let byDate = car.nextServiceDate.map { !$0.isEmpty && $0 <= cutoff } ?? false
            let byKm = car.nextServiceKm.map { $0 > 0 && Decimal($0) - Decimal(car.odometer) <= 500 } ?? false
            return byDate || byKm
        }
    }

    func status(of car: Car) -> CarStatus {
        if activeByCar[car.id] != nil { return .rented }
        return car.unavailable ? .unavailable : .available
    }

    func money(_ minor: Decimal) -> String {
        (minor / 100).formatted(.currency(code: state.settings.currency)
            .locale(Locale(identifier: "ru_KZ")).precision(.fractionLength(0...2)))
    }

    func carLabel(_ id: String?) -> String? {
        id.flatMap { carsByID[$0]?.name }
    }
}

extension Rental {
    func covers(_ date: String) -> Bool { start <= date && (end.isEmpty || date <= end) }
}

struct RentalDayKey: Hashable {
    let rentalID, date: String
}

enum DayCondition: String, Codable, CaseIterable {
    case regular, off, custom
    var title: String {
        switch self {
        case .regular: return "Обычная ставка"
        case .off: return "Выходной"
        case .custom: return "Особая сумма"
        }
    }
}

struct LocalDayEdit: Codable {
    let rentalID, carID, currency, date: String
    let isDemo: Bool
    let condition: DayCondition
    let amount: Int
    let reason: String

    var key: RentalDayKey { RentalDayKey(rentalID: rentalID, date: date) }
    var rule: DayRule? {
        condition == .regular ? nil : DayRule(rentalId: rentalID, date: date, amount: amount,
                                                kind: condition.rawValue, reason: reason)
    }
}

struct PaymentDay: Identifiable {
    let id: String
    let inPeriod: [Rental]
    let choices: [Rental]
    let payments: [Transaction]
    let rules: [String: DayRule]
    let charged, received: Decimal

    func rate(for rental: Rental) -> Int { rules[rental.id]?.amount ?? rental.rate }
    var quickRental: Rental? {
        guard choices.count == 1, let rental = inPeriod.first, payments.isEmpty,
              rules[rental.id] == nil, rental.rate > 0 else { return nil }
        return rental
    }
    var hasShortfall: Bool {
        inPeriod.contains { rental in
            let paid = payments.filter { $0.rentalId == rental.id }.reduce(Decimal.zero) { $0 + Decimal($1.amount) }
            return paid < Decimal(rate(for: rental))
        }
    }
}

struct PaymentMonth {
    struct Row: Identifiable {
        var id: String { car.id }
        let car: Car
        let rentals: [Rental]
        let days: [PaymentDay]
        let debt: Decimal
        var received: Decimal { days.reduce(0) { $0 + $1.received } }
        var charged: Decimal { days.reduce(0) { $0 + $1.charged } }
    }
    let dates: [String]
    let rows: [Row]
    let names: [String: String]

    init(report: FleetReport, month: Date, query: String = "", carID: String? = nil) {
        let calendar = FleetDay.calendar()
        let start = calendar.dateInterval(of: .month, for: month)!.start
        let dates = calendar.range(of: .day, in: .month, for: start)!.map { day in
            FleetDay.key(calendar.date(byAdding: .day, value: day - 1, to: start)!, zone: "UTC")
        }
        self.dates = dates
        let first = dates[0], last = dates[dates.count - 1]
        let names = Dictionary(uniqueKeysWithValues: (report.state.renters ?? []).map { ($0.id, $0.name) })
        self.names = names
        let rentalsByCar = Dictionary(grouping: report.state.rentals, by: \.carId)
        let payments = report.payments.filter { $0.date >= first && $0.date <= last }
        let paymentsByCar = Dictionary(grouping: payments, by: \.carId)
        let rules = Dictionary(grouping: (report.state.dayRules ?? []).filter { $0.date >= first && $0.date <= last }, by: \.rentalId)
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        rows = report.garageCars.compactMap { car in
            guard carID == nil || carID == car.id else { return nil }
            let rentals = (rentalsByCar[car.id] ?? []).sorted { $0.start < $1.start }
            let labels = [car.name, car.plate] + rentals.compactMap { $0.renterId.flatMap { names[$0] } }
            guard search.isEmpty || labels.joined(separator: " ").localizedCaseInsensitiveContains(search) else { return nil }
            let receipts = paymentsByCar[car.id] ?? []
            let receiptRentals = Set(receipts.compactMap(\.rentalId))
            let visibleRentals = rentals.filter { ($0.start <= last && ($0.end.isEmpty || $0.end >= first)) || receiptRentals.contains($0.id) }
            let byDay = Dictionary(grouping: receipts, by: \.date)
            let dayRules = Dictionary(grouping: visibleRentals.flatMap { rules[$0.id] ?? [] }, by: \.date)
            let days = dates.map { date in
                let active = date <= report.today ? visibleRentals.filter { $0.covers(date) } : []
                let entries = byDay[date] ?? []
                let ids = Set(active.map(\.id) + entries.compactMap(\.rentalId))
                let conditions = Dictionary((dayRules[date] ?? []).map { ($0.rentalId, $0) }, uniquingKeysWith: { first, _ in first })
                return PaymentDay(id: date, inPeriod: active, choices: visibleRentals.filter { ids.contains($0.id) },
                                  payments: entries, rules: conditions,
                                  charged: active.reduce(0) { $0 + Decimal(conditions[$1.id]?.amount ?? $1.rate) },
                                  received: entries.reduce(0) { $0 + Decimal($1.amount) })
            }
            return Row(car: car, rentals: visibleRentals, days: days,
                       debt: rentals.reduce(0) { $0 + (report.debtByRental[$1.id] ?? 0) })
        }
    }
}

struct DailyReceipts: Identifiable {
    let date: String
    let amount: Decimal
    var id: String { date }
}

extension FleetReport {
    var receiptsLastWeek: [DailyReceipts] {
        guard let end = FleetDay.date(today) else { return [] }
        let calendar = FleetDay.calendar()
        let days = (-6...0).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: end).map { FleetDay.key($0, zone: "UTC") }
        }
        guard let first = days.first else { return [] }
        var amounts: [String: Decimal] = [:]
        for payment in payments.prefix(while: { $0.date >= first }) {
            amounts[payment.date, default: 0] += Decimal(payment.amount)
        }
        return days.map { DailyReceipts(date: $0, amount: amounts[$0, default: 0]) }
    }
}

extension Car {
    var serviceSchedule: String {
        let date = nextServiceDate.flatMap { $0.isEmpty ? nil : FleetDay.display($0) }
        let km = nextServiceKm.flatMap { $0 > 0 ? "\($0.formatted()) км" : nil }
        return [date, km].compactMap { $0 }.joined(separator: " · ")
    }
}
