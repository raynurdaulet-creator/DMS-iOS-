import Foundation
import Combine

enum FleetSource: String, Codable {
    case demo, file, server, device
    var title: String {
        switch self {
        case .demo: return "Демоданные"
        case .device: return "На устройстве"
        case .file: return "Из файла"
        case .server: return "С сервера"
        }
    }
}

struct SavedFleet: Codable {
    let source: FleetSource
    let date: Date
    let snapshot: Envelope

    static func localGarage() -> Self {
        let state = FleetState(settings: Settings(currency: "KZT", timezone: "Asia/Almaty"),
                               cars: [], rentals: [], transactions: [], services: [])
        return Self(source: .device, date: .now, snapshot: Envelope(state: state))
    }

    private enum CodingKeys: String, CodingKey { case source, date, document, snapshot }

    init(source: FleetSource, date: Date, snapshot: Envelope) {
        self.source = source
        self.date = date
        self.snapshot = snapshot
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        source = try fields.decode(FleetSource.self, forKey: .source)
        date = try fields.decode(Date.self, forKey: .date)
        if let document = try fields.decodeIfPresent(Data.self, forKey: .document) {
            snapshot = try Envelope.read(document)
        } else {
            snapshot = try fields.decode(Envelope.self, forKey: .snapshot)
        }
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(source, forKey: .source)
        try fields.encode(date, forKey: .date)
        let document = try snapshot.originalJSON ?? JSONEncoder().encode(snapshot)
        try fields.encode(document, forKey: .document)
    }
}

enum FleetIO {
    static func endpoint(_ address: String) throws -> URL {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, var parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil
        else { throw FleetError.invalidAddress }
        while parts.percentEncodedPath.hasSuffix("/") { parts.percentEncodedPath.removeLast() }
        guard let url = parts.url else { throw FleetError.invalidAddress }
        return parts.path.hasSuffix("/api/state") ? url : url.appendingPathComponent("api").appendingPathComponent("state")
    }

    static func loadFile(_ url: URL) throws -> Envelope {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let json = try url.pathExtension.lowercased() == "zip" ? FleetArchive.exportJSON(in: bytes) : bytes
        do { return try Envelope.read(json) }
        catch is DecodingError { throw FleetError.wrongFormat }
    }

    static func fetch(_ url: URL) async throws -> Envelope {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if [401, 403].contains(http.statusCode) { throw FleetError.accessDenied }
        guard (200..<300).contains(http.statusCode) else { throw FleetError.http(http.statusCode) }
        if response.mimeType == "text/html" { throw FleetError.accessDenied }
        do { return try Envelope.read(bytes) }
        catch is DecodingError { throw FleetError.wrongFormat }
    }

    static func persist<T: Encodable>(_ value: T, at url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let bytes = try JSONEncoder().encode(value)
        #if os(iOS)
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: url, options: .atomic)
        #endif
    }
}

enum PaymentError: LocalizedError {
    case busy, differentRental, invalidAmount, invalidDate, conflictingID, dayChanged

    var errorDescription: String? {
        switch self {
        case .dayChanged: return "Отметка дня изменилась. Откройте ячейку ещё раз."
        case .busy: return "Данные обновляются. Повторите сохранение."
        case .differentRental: return "Данные аренды изменились. Откройте её карточку заново."
        case .invalidAmount: return "Введите сумму от 0,01 до 1 000 000 000 с точностью до двух знаков."
        case .invalidDate: return "Выберите сегодняшнюю или прошедшую дату."
        case .conflictingID: return "С этим идентификатором уже сохранена другая операция."
        }
    }
}

// Imports replace the source snapshot. Payments entered on this device live independently of it.
private actor PaymentLedger {
    static let shared = PaymentLedger()

    func read(at url: URL) throws -> [RentalPayment] {
        do { return try JSONDecoder().decode([RentalPayment].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func readEdits(at url: URL) throws -> [LocalDayEdit] {
        do { return try JSONDecoder().decode([LocalDayEdit].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func save(_ edit: LocalDayEdit, at url: URL) throws -> [LocalDayEdit] {
        var edits = try readEdits(at: url)
        edits.removeAll { $0.key == edit.key && $0.carID == edit.carID && $0.currency == edit.currency && $0.isDemo == edit.isDemo }
        edits.append(edit)
        try FleetIO.persist(edits, at: url)
        return edits
    }

    func remove(_ payment: RentalPayment, at url: URL) throws -> [RentalPayment] {
        var entries = try read(at: url)
        guard let index = entries.firstIndex(of: payment) else { throw PaymentError.dayChanged }
        entries.remove(at: index)
        try FleetIO.persist(entries, at: url)
        return entries
    }

    func append(_ payment: RentalPayment, at url: URL, quick: Bool, editsURL: URL) throws -> [RentalPayment] {
        var entries = try read(at: url)
        if let existing = entries.first(where: { $0.id == payment.id }) {
            guard existing == payment else { throw PaymentError.conflictingID }
            return entries
        }
        if quick, let edit = try readEdits(at: editsURL).first(where: {
            $0.date == payment.date && $0.rentalID == payment.rentalID && $0.carID == payment.carID
                && $0.currency == payment.currency && $0.isDemo == payment.isDemo
        }), edit.condition != .regular { throw PaymentError.dayChanged }
        if quick && entries.contains(where: { $0.date == payment.date && $0.carID == payment.carID
            && $0.currency == payment.currency && $0.isDemo == payment.isDemo }) { throw PaymentError.dayChanged }
        entries.append(payment)
        try FleetIO.persist(entries, at: url)
        return entries
    }
}

private actor LocalGarage {
    static let shared = LocalGarage()

    func read(at url: URL) throws -> [Car] {
        do { return try JSONDecoder().decode([Car].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func readRepairs(at url: URL) throws -> [LocalRepair] {
        do { return try JSONDecoder().decode([LocalRepair].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func append(_ repair: LocalRepair, at url: URL) throws -> [LocalRepair] {
        var records = try readRepairs(at: url)
        if let prior = records.first(where: { $0.service.id == repair.service.id }) {
            guard prior == repair else { throw RepairError.conflict }
            return records
        }
        records.append(repair)
        try FleetIO.persist(records, at: url)
        return records
    }

    func readHandovers(at url: URL) throws -> [RentalHandover] {
        do { return try JSONDecoder().decode([RentalHandover].self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func append(_ event: RentalHandover, after known: [RentalHandover], at url: URL) throws -> [RentalHandover] {
        var events = try readHandovers(at: url)
        if let prior = events.first(where: { $0.id == event.id }) {
            guard prior == event else { throw HandoverError.changed }
            return events
        }
        guard events == known else { throw HandoverError.changed }
        events.append(event)
        try FleetIO.persist(events, at: url)
        return events
    }

    func readArchive(at url: URL) throws -> Set<GarageArchiveKey> {
        do { return try JSONDecoder().decode(Set<GarageArchiveKey>.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }

    func setArchived(_ archived: Bool, key: GarageArchiveKey, at url: URL) throws -> Set<GarageArchiveKey> {
        var keys = try readArchive(at: url)
        if archived { keys.insert(key) } else { keys.remove(key) }
        try FleetIO.persist(keys, at: url)
        return keys
    }

    func add(_ car: Car, imported: [Car], at url: URL) throws -> [Car] {
        var cars = try read(at: url)
        guard !imported.contains(where: { $0.id == car.id || $0.plateKey == car.plateKey })
        else { throw GarageError.duplicatePlate }
        if let existing = cars.first(where: { $0.id == car.id }),
           existing.plateKey == car.plateKey, existing.name == car.name, existing.odometer == car.odometer { return cars }
        guard !cars.contains(where: { $0.id == car.id || $0.plateKey == car.plateKey })
        else { throw GarageError.duplicatePlate }
        cars.append(car)
        try FleetIO.persist(cars, at: url)
        return cars
    }
}

@MainActor
final class FleetStore: ObservableObject {
    @Published private(set) var report: FleetReport
    @Published private(set) var source: FleetSource = .demo
    @Published private(set) var saved: SavedFleet?
    @Published private(set) var busy = false
    @Published private(set) var restoring = true
    @Published private(set) var problem: String?
    @Published var serverAddress: String

    private let cacheURL: URL
    private var deviceCars: [Car] = []
    private var renterProfiles: [RenterProfile] = []
    private var rentersURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("renters") }

    func localRenter(id: String) -> RenterProfile? {
        guard source != .demo, let uuid = UUID(uuidString: id) else { return nil }
        return renterProfiles.first { $0.id == uuid }
    }

    func documentURL(for profile: RenterProfile, kind: RenterDocumentKind) -> URL? {
        profile.document(kind, in: rentersURL.appendingPathComponent(profile.id.uuidString.lowercased()))
    }

    private var repairs: [LocalRepair] = []
    private var repairsURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("repairs.json") }
    private var handovers: [RentalHandover] = []
    private var handoversURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("handovers.json") }
    private var baseState: FleetState? { source == .demo ? Envelope.demo().state : saved?.snapshot.state }
    private var archive: Set<GarageArchiveKey> = []
    private var archiveURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("garage-archive.json") }
    private var carsURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("cars.json") }
    private var ledgerURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("payments.json") }
    private var editsURL: URL { cacheURL.deletingPathExtension().appendingPathExtension("days.json") }
    private var dayEdits: [LocalDayEdit] = []
    private var localPayments: [RentalPayment] = []
    private let initialDocument: URL?
    private let defaults: UserDefaults
    private var restoreStarted = false

    init(defaults: UserDefaults = .standard, cacheURL: URL? = nil,
         initialDocument: URL? = Bundle.main.url(forResource: "autopark", withExtension: "json", subdirectory: "DMSLocalImport.bundle")) {
        self.defaults = defaults
        self.initialDocument = initialDocument
        self.cacheURL = cacheURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DMS", isDirectory: true).appendingPathComponent("snapshot.json")
        let host = (Bundle.main.object(forInfoDictionaryKey: "DMSDefaultServerHost") as? String) ?? ""
        serverAddress = defaults.string(forKey: "dms.server") ?? (host.isEmpty ? "" : "https://" + host)
        report = FleetReport(Envelope.demo().state)
    }

    func restore() async {
        guard !restoreStarted else { return }
        restoreStarted = true
        defer { restoring = false }
        let url = cacheURL
        do { repairs = try await LocalGarage.shared.readRepairs(at: repairsURL) }
        catch { problem = "Не удалось открыть ремонты, сохранённые на устройстве." }
        do { handovers = try await LocalGarage.shared.readHandovers(at: handoversURL) }
        catch { problem = "Не удалось прочитать выдачи и возвраты машин." }
        do { archive = try await LocalGarage.shared.readArchive(at: archiveURL) }
        catch { problem = "Не удалось открыть архив гаража." }
        do { renterProfiles = try await LocalRenterFiles.shared.read(at: rentersURL) }
        catch { problem = "Не удалось открыть карточки арендаторов на этом устройстве." }
        do { deviceCars = try await LocalGarage.shared.read(at: carsURL) }
        catch { problem = "Не удалось открыть автомобили, добавленные на этом устройстве." }
        do {
            localPayments = try await PaymentLedger.shared.read(at: ledgerURL)
        } catch {
            problem = "Не удалось прочитать оплаты, записанные на этом устройстве."
        }
        do { dayEdits = try await PaymentLedger.shared.readEdits(at: editsURL) }
        catch { problem = "Не удалось прочитать сохранённые условия по дням." }
        report = FleetReport(Envelope.demo().state, localPayments: localPayments, dayEdits: dayEdits, isDemo: true, archive: archive, handovers: handovers, repairs: repairs)
        do {
            let cached = try await Task.detached(priority: .userInitiated) { () throws -> SavedFleet? in
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                return try JSONDecoder().decode(SavedFleet.self, from: Data(contentsOf: url))
            }.value
            saved = cached
            if let cached {
                if !defaults.bool(forKey: "dms.prefersDemo") {
                    report = await makeReport(cached.snapshot.state, source: cached.source)
                    source = cached.source
                }
            } else if let initialDocument {
                let snapshot = try await Task.detached(priority: .userInitiated) { try FleetIO.loadFile(initialDocument) }.value
                try await accept(snapshot, source: .file)
            } else if !deviceCars.isEmpty || !renterProfiles.isEmpty {
                let local = SavedFleet.localGarage()
                saved = local
                if !defaults.bool(forKey: "dms.prefersDemo") {
                    report = await makeReport(local.snapshot.state, source: .device)
                    source = .device
                }
            }
        } catch {
            problem = "Не удалось открыть сохранённый снимок. Можно повторно импортировать исходный JSON."
        }
    }

    func importFile(_ url: URL) async {
        guard !busy, !restoring else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let snapshot = try await Task.detached(priority: .userInitiated) { try FleetIO.loadFile(url) }.value
            try await accept(snapshot, source: .file)
        } catch { problem = error.localizedDescription }
    }

    func refresh() async {
        guard !busy, !restoring else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let url = try FleetIO.endpoint(serverAddress)
            let snapshot = try await FleetIO.fetch(url)
            try await accept(snapshot, source: .server)
            defaults.set(url.absoluteString, forKey: "dms.server")
        } catch { problem = error.localizedDescription }
    }

    private func accept(_ snapshot: Envelope, source: FleetSource) async throws {
        let cache = SavedFleet(source: source, date: .now, snapshot: snapshot)
        let url = cacheURL
        try await Task.detached(priority: .userInitiated) { try FleetIO.persist(cache, at: url) }.value
        report = await makeReport(snapshot.state, source: source)
        saved = cache
        self.source = source
        defaults.set(false, forKey: "dms.prefersDemo")
    }

    private func makeReport(_ state: FleetState, source: FleetSource) async -> FleetReport {
        let entries = localPayments, edits = dayEdits, cars = deviceCars, archive = self.archive, events = handovers, repairs = self.repairs
        let renters = source == .demo ? [] : renterProfiles.map(\.renter)
        return await Task.detached(priority: .userInitiated) {
            var state = state
            if !renters.isEmpty {
                let imported = state.renters ?? []
                let ids = Set(imported.map(\.id))
                state.renters = imported + renters.filter { !ids.contains($0.id) }
            }
            return FleetReport(state, localPayments: entries, dayEdits: edits, deviceCars: cars, isDemo: source == .demo, archive: archive, handovers: events, repairs: repairs)
        }.value
    }

    func addRenter(_ draft: NewRenter) async throws {
        guard !busy, !restoring else { throw PaymentError.busy }
        let profile = try draft.profile()
        let workingFleet = saved ?? SavedFleet.localGarage()
        busy = true
        defer { busy = false }
        renterProfiles = try await LocalRenterFiles.shared.add(draft, profile: profile, at: rentersURL)
        saved = workingFleet
        report = await makeReport(workingFleet.snapshot.state, source: workingFleet.source)
        source = workingFleet.source
        defaults.set(false, forKey: "dms.prefersDemo")
    }

    func addVehicle(_ input: NewVehicle) async throws {
        guard !busy, !restoring else { throw PaymentError.busy }
        let car = try input.car()
        let workingFleet = saved ?? SavedFleet.localGarage()
        busy = true
        defer { busy = false }
        deviceCars = try await LocalGarage.shared.add(car, imported: workingFleet.snapshot.state.cars, at: carsURL)
        saved = workingFleet
        report = await makeReport(workingFleet.snapshot.state, source: workingFleet.source)
        source = workingFleet.source
        defaults.set(false, forKey: "dms.prefersDemo")
    }

    func setArchived(_ archived: Bool, key: GarageArchiveKey) async throws {
        guard !busy, !restoring else { throw PaymentError.busy }
        guard let car = report.carsByID[key.carID], key == GarageArchiveKey(car, demo: source == .demo),
              let state = source == .demo ? Envelope.demo().state : saved?.snapshot.state
        else { throw GarageError.changedVehicle }
        busy = true
        defer { busy = false }
        archive = try await LocalGarage.shared.setArchived(archived, key: key, at: archiveURL)
        report = await makeReport(state, source: source)
    }

    func addRepair(_ draft: NewRepair, currency: String) async throws {
        guard !restoring, !busy else { throw PaymentError.busy }
        guard let state = baseState, currency == state.settings.currency else { throw RepairError.conflict }
        let repair = try draft.record(currency: currency, zone: state.settings.timezone)
        guard report.garageCars.contains(where: { GarageArchiveKey($0, demo: source == .demo) == repair.car })
        else { throw RepairError.vehicle }
        if let existing = report.state.services.first(where: { $0.id == repair.service.id }) {
            guard existing == repair.service else { throw RepairError.conflict }
            return
        }
        busy = true
        defer { busy = false }
        repairs = try await LocalGarage.shared.append(repair, at: repairsURL)
        report = await makeReport(state, source: source)
    }

    func handover(_ event: RentalHandover) async throws {
        guard !restoring, !busy else { throw PaymentError.busy }
        if let prior = handovers.first(where: { $0.id == event.id }) {
            guard prior == event else { throw HandoverError.changed }
            return
        }
        guard let state = baseState, FleetDay.key(.now, zone: state.settings.timezone) == event.date else { throw HandoverError.changed }
        try event.validate(in: report, demo: source == .demo)
        busy = true
        defer { busy = false }
        do {
            handovers = try await LocalGarage.shared.append(event, after: handovers, at: handoversURL)
        } catch HandoverError.changed {
            handovers = try await LocalGarage.shared.readHandovers(at: handoversURL)
            report = await makeReport(state, source: source)
            throw HandoverError.changed
        }
        report = await makeReport(state, source: source)
    }

    func recordPayment(_ payment: RentalPayment, quick: Bool = false) async throws {
        guard !restoring, !busy else { throw PaymentError.busy }
        guard let base = baseState else { throw PaymentError.differentRental }
        let state = report.state
        let rental = state.rentals.first { $0.id == payment.rentalID }
        guard payment.belongs(to: rental, currency: state.settings.currency, isDemo: source == .demo),
              state.cars.contains(where: { $0.id == payment.carID }) else { throw PaymentError.differentRental }
        guard (1...RentalPayment.maximumAmount).contains(payment.amount) else { throw PaymentError.invalidAmount }
        guard FleetDay.date(payment.date) != nil, payment.date <= FleetDay.key(.now, zone: state.settings.timezone)
        else { throw PaymentError.invalidDate }
        if quick {
            let active = state.rentals.filter { $0.carId == payment.carID && $0.covers(payment.date) }
            guard active.count == 1, active.first?.id == payment.rentalID, rental?.rate == payment.amount,
                  !(report.state.dayRules ?? []).contains(where: { $0.date == payment.date && $0.rentalId == payment.rentalID }),
                  !report.payments.contains(where: { $0.date == payment.date && $0.carId == payment.carID })
            else { throw PaymentError.dayChanged }
        }
        let entry = payment.transaction
        if let existing = state.transactions.first(where: { $0.id == entry.id }), existing != entry {
            throw PaymentError.conflictingID
        }
        busy = true
        defer { busy = false }
        localPayments = try await PaymentLedger.shared.append(payment, at: ledgerURL, quick: quick, editsURL: editsURL)
        report = await makeReport(base, source: source)
    }

    func undoQuickPayment(_ payment: RentalPayment) async throws {
        guard !restoring, !busy else { throw PaymentError.busy }
        let state = report.state
        guard let base = baseState, payment.belongs(to: state.rentals.first { $0.id == payment.rentalID },
                                         currency: state.settings.currency, isDemo: source == .demo),
              !base.transactions.contains(where: { $0.id == payment.transaction.id })
        else { throw PaymentError.dayChanged }
        busy = true
        defer { busy = false }
        localPayments = try await PaymentLedger.shared.remove(payment, at: ledgerURL)
        report = await makeReport(base, source: source)
    }

    func saveDay(_ edit: LocalDayEdit) async throws {
        guard !restoring, !busy else { throw PaymentError.busy }
        let state = report.state
        guard let base = baseState, edit.isDemo == (source == .demo), edit.currency == state.settings.currency,
              let rental = state.rentals.first(where: { $0.id == edit.rentalID && $0.carId == edit.carID })
        else { throw PaymentError.differentRental }
        guard FleetDay.date(edit.date) != nil, edit.date <= FleetDay.key(.now, zone: state.settings.timezone),
              rental.covers(edit.date) else { throw PaymentError.invalidDate }
        guard (0...RentalPayment.maximumAmount).contains(edit.amount),
              edit.condition != .off || edit.amount == 0 else { throw PaymentError.invalidAmount }
        busy = true
        defer { busy = false }
        dayEdits = try await PaymentLedger.shared.save(edit, at: editsURL)
        report = await makeReport(base, source: source)
    }

    func showDemo() {
        guard !busy, !restoring else { return }
        report = FleetReport(Envelope.demo().state, localPayments: localPayments, dayEdits: dayEdits, isDemo: true, archive: archive, handovers: handovers, repairs: repairs)
        source = .demo
        defaults.set(true, forKey: "dms.prefersDemo")
        problem = nil
    }

    func showSaved() async {
        guard !busy, !restoring, let saved else { return }
        busy = true
        report = await makeReport(saved.snapshot.state, source: saved.source)
        source = saved.source
        defaults.set(false, forKey: "dms.prefersDemo")
        problem = nil
        busy = false
    }

    func updateDay() async {
        guard !busy, !restoring,
              FleetDay.key(.now, zone: report.state.settings.timezone) != report.today else { return }
        if source == .demo { showDemo() } else { await showSaved() }
    }

    func showImportError(_ error: Error) {
        guard (error as NSError).code != NSUserCancelledError else { return }
        problem = error.localizedDescription
    }
}
