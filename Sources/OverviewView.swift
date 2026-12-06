import SwiftUI

enum OverviewLayout: String, CaseIterable {
    case finance, fleet

    var title: String { self == .finance ? "Финансы" : "Автопарк" }
}

struct OverviewView: View {
    @EnvironmentObject private var store: FleetStore
    @AppStorage("dms.overview.layout") private var layout = OverviewLayout.finance
    let openGarage: () -> Void
    let openPayments: () -> Void

    var body: some View {
        ScrollView {
            OverviewDashboard(report: store.report, layout: $layout,
                              openGarage: openGarage, openPayments: openPayments)
                .padding(.horizontal, 16).padding(.bottom, 24)
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
        }
        .background(DMSColor.screen)
        .navigationTitle("Обзор")
        .navigationDestination(for: String.self) { VehicleView(carID: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text(store.source.title).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityLabel("Источник данных: " + store.source.title)
            }
        }
    }
}

struct OverviewDashboard: View {
    @StateObject private var handover = HandoverPresentation()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let report: FleetReport
    @Binding var layout: OverviewLayout
    let openGarage: () -> Void
    let openPayments: () -> Void

    private var financeInk: Color { scheme == .dark ? Color(red: 0.77, green: 0.98, blue: 0.88) : Color(red: 0.05, green: 0.24, blue: 0.20) }
    private var financeColor: Color { scheme == .dark ? Color(red: 0.42, green: 0.87, blue: 0.68) : Color(red: 0.03, green: 0.42, blue: 0.30) }
    private var financePaper: Color { scheme == .dark ? Color(red: 0.06, green: 0.17, blue: 0.14) : Color(red: 0.85, green: 0.95, blue: 0.89) }
    private var fleetAccent: Color {
        scheme == .dark ? Color(red: 0.55, green: 0.85, blue: 0.80) : Color(red: 0.09, green: 0.36, blue: 0.33)
    }
    private var fleetPaper: Color {
        scheme == .dark ? Color(red: 0.09, green: 0.16, blue: 0.16) : Color(red: 0.87, green: 0.93, blue: 0.91)
    }
    private var todayText: String { FleetDay.display(report.today) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Вид главного экрана", selection: $layout) {
                ForEach(OverviewLayout.allCases, id: \.self) { choice in Text(choice.title).tag(choice) }
            }.pickerStyle(.segmented)
            if layout == .finance {
                financeHero
                receiptChart
                if !report.payments.isEmpty { recentPayments }
                garageSection
            } else {
                let counts = Dictionary(grouping: report.garageCars, by: report.status(of:)).mapValues(\.count)
                let rented = counts[.rented, default: 0]
                let free = counts[.available, default: 0]
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 10) {
                        fleetHero(rented: rented, free: free, parked: counts[.unavailable, default: 0])
                        handoverButtons(primaryMode: free > 0 ? .issue : (rented > 0 ? .receive : nil))
                    }
                    garageSection
                    serviceSection
                    paymentsShortcut
                }
                .tint(fleetAccent)
                .sheet(item: $handover.mode) { HandoverForm(mode: $0) }
            }
        }
    }

    private func handoverButtons(primaryMode: HandoverMode?) -> some View {
        let buttons = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        return buttons {
            handoverButton(.receive, icon: "arrow.down.left", primary: primaryMode == .receive)
            handoverButton(.issue, icon: "arrow.up.right", primary: primaryMode == .issue)
        }
    }

    private func handoverButton(_ mode: HandoverMode, icon: String, primary: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button { handover.mode = mode } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).accessibilityHidden(true)
                Text(mode.rawValue)
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(primary ? (scheme == .dark ? Color.black : .white) : fleetAccent)
            .background(primary ? fleetAccent : DMSColor.surface, in: shape)
            .overlay { shape.strokeBorder(fleetAccent.opacity(primary ? 0 : 0.30), lineWidth: 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
    }

    private var financeHero: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline) {
                Label("Поступления", systemImage: "arrow.down.left")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(todayText).font(.caption).multilineTextAlignment(.trailing)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Получено за месяц").font(.subheadline)
                Text(report.money(report.monthReceipts))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }.accessibilityElement(children: .combine)
            Rectangle().fill(financeInk.opacity(0.20)).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { debt; Spacer(minLength: 8); calendarButton }
                VStack(alignment: .leading, spacing: 12) { debt; calendarButton }
            }
        }
        .padding(20).foregroundStyle(financeInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(financePaper, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var debt: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Долг по арендам").font(.caption)
            Text(report.money(report.totalDebt)).font(.headline).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private var calendarButton: some View {
        Button(action: openPayments) {
            Label("К оплатам", systemImage: "calendar")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(financeInk, in: Capsule())
                .foregroundStyle(financePaper)
        }.buttonStyle(.plain).accessibilityLabel("Открыть таблицу оплат")
    }

    private var receiptChart: some View {
        let days = report.receiptsLastWeek
        let highest = days.map(\.amount).max() ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            Text("Последние 7 дней").font(.headline)
            if highest > 0 {
                HStack(alignment: .bottom, spacing: 7) {
                    ForEach(days) { day in
                        let ratio = NSDecimalNumber(decimal: day.amount / highest).doubleValue
                        let height = CGFloat(max(0, min(1, ratio))) * 48
                        VStack(spacing: 6) {
                            VStack {
                                Spacer(minLength: 0)
                                if height > 0 {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(financeColor)
                                        .frame(maxWidth: 30).frame(height: max(1, height))
                                }
                            }.frame(height: 48)
                            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
                            Text(String(Int(day.date.suffix(2)) ?? 0)).font(.caption2.monospacedDigit())
                                .foregroundStyle(day.date == report.today ? Color.primary : .secondary)
                        }.frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(FleetDay.display(day.date))
                            .accessibilityValue(report.money(day.amount))
                    }
                }
                if let peak = days.last(where: { $0.amount == highest }) {
                    Text("Максимум · " + FleetDay.display(peak.date) + " · " + report.money(highest))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("За эти дни оплат пока нет").font(.subheadline).foregroundStyle(.secondary)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var recentPayments: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Последние оплаты").font(.title3.bold())
            VStack(spacing: 0) {
                ForEach(Array(report.payments.prefix(3).enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    PaymentRow(entry: entry, report: report).padding(.vertical, 5)
                }
            }.padding(.horizontal, 16).padding(.vertical, 4)
                .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private func fleetHero(rented: Int, free: Int, parked: Int) -> some View {
        let count = rented + free + parked
        let fraction = count == 0 ? 0 : Double(rented) / Double(count)
        let percentage = count == 0 ? "—" : fraction.formatted(.percent.precision(.fractionLength(0)))
        let metrics = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        return VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text("Занятость парка").font(.headline)
                    Spacer(minLength: 12)
                    fleetDate
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Занятость парка").font(.headline)
                    fleetDate
                }
            }
            HStack(spacing: 18) {
                Text(percentage)
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit().fixedSize(horizontal: true, vertical: false)
                if !typeSize.isAccessibilitySize {
                    occupancyMeter(fraction).frame(maxWidth: .infinity).frame(height: 9)
                }
            }
            .foregroundStyle(fleetAccent)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Доля машин в аренде")
            .accessibilityValue(count == 0 ? "Гараж пуст" : percentage)
            Rectangle().fill(fleetAccent.opacity(0.20)).frame(height: 1)
            metrics {
                fleetMetric("В аренде", rented)
                fleetMetric("Свободны", free)
                fleetMetric("Недоступны", parked)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fleetPaper, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var fleetDate: some View {
        Text(todayText).font(.caption).foregroundStyle(.secondary)
    }

    private func occupancyMeter(_ fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                fleetAccent.opacity(0.15)
                fleetAccent.frame(width: geometry.size.width * fraction)
            }
            .mask {
                HStack(spacing: 3) {
                    ForEach(0..<12, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                    }
                }
            }
        }.accessibilityHidden(true)
    }

    private func fleetMetric(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value.formatted()).font(.system(.title3, design: .rounded, weight: .semibold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label).accessibilityValue(value.formatted())
    }

    private var serviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Ближайшее ТО").font(.title3.bold())
                Spacer()
                NavigationLink("Все ТО") { ServiceView() }.font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            }
            VStack(alignment: .leading, spacing: 0) {
                if report.serviceDue.isEmpty {
                    Text("В ближайшие 7 дней или 500 км планового ТО нет.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 12)
                } else {
                    ForEach(Array(report.serviceDue.prefix(2).enumerated()), id: \.element.id) { index, car in
                        if index > 0 { Divider() }
                        NavigationLink { VehicleView(carID: car.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "wrench.and.screwdriver.fill")
                                    .foregroundStyle(fleetAccent)
                                    .frame(width: 34, height: 34)
                                    .background(fleetPaper, in: RoundedRectangle(cornerRadius: 10))
                                    .accessibilityHidden(true)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(car.name).font(.subheadline.weight(.semibold))
                                    Text(car.serviceSchedule).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                chevron
                            }.padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading)
            .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var garageSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Гараж").font(.title3.bold())
                Spacer()
                Button(report.garageCars.isEmpty ? "Открыть гараж" : "Все машины", action: openGarage)
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }
            if !report.garageCars.isEmpty {
                GarageGrid(cars: Array(report.garageCars.prefix(4)), report: report,
                           fleetAccent: layout == .fleet ? fleetAccent : nil)
            } else {
                Text("В гараже пока нет машин.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var paymentsShortcut: some View {
        Button(action: openPayments) {
            HStack {
                Image(systemName: "calendar").foregroundStyle(fleetAccent).accessibilityHidden(true)
                Text("Таблица оплат")
                Spacer()
                chevron
            }.font(.headline).padding(16).frame(maxWidth: .infinity)
                .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(.plain)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            .foregroundStyle(.secondary).accessibilityHidden(true)
    }
}
