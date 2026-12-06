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
    @ScaledMetric(relativeTo: .body) private var dialSize: CGFloat = 102
    let report: FleetReport
    @Binding var layout: OverviewLayout
    let openGarage: () -> Void
    let openPayments: () -> Void

    private var financeInk: Color { scheme == .dark ? Color(red: 0.77, green: 0.98, blue: 0.88) : Color(red: 0.05, green: 0.24, blue: 0.20) }
    private var financeColor: Color { scheme == .dark ? Color(red: 0.42, green: 0.87, blue: 0.68) : Color(red: 0.03, green: 0.42, blue: 0.30) }
    private var financePaper: Color { scheme == .dark ? Color(red: 0.06, green: 0.17, blue: 0.14) : Color(red: 0.85, green: 0.95, blue: 0.89) }
    private let lavender = Color(red: 0.77, green: 0.73, blue: 1)
    private let sky = Color(red: 0.53, green: 0.83, blue: 0.97)
    private let parkedColor = Color(red: 0.67, green: 0.69, blue: 0.77)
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
                handoverButtons
                fleetHero
                serviceSection
                garageSection
                paymentsShortcut
            }
        }
    }

    private var handoverButtons: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            handoverButton(.receive, icon: "arrow.down.left")
            handoverButton(.issue, icon: "arrow.up.right")
        }
        .sheet(item: $handover.mode) { HandoverForm(mode: $0) }
    }

    private func handoverButton(_ mode: HandoverMode, icon: String) -> some View {
        Button { handover.mode = mode } label: {
            Label(mode.rawValue, systemImage: icon)
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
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

    private var fleetHero: some View {
        let count = report.garageCars.count
        let rented = report.garageCars.filter { report.status(of: $0) == .rented }.count
        let free = report.garageCars.filter { report.status(of: $0) == .available }.count
        let parked = count - rented - free
        return VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline) {
                Label("Занятость парка", systemImage: "car.side.fill").font(.headline)
                Spacer()
                Text(todayText).font(.caption).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.trailing)
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 16) { dial(rented, total: count); legend(rented, free, parked) }
            } else {
                HStack(spacing: 20) { dial(rented, total: count); legend(rented, free, parked) }
            }
        }
        .padding(20).foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.14, blue: 0.23),
                                            Color(red: 0.18, green: 0.20, blue: 0.34)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func dial(_ rented: Int, total: Int) -> some View {
        let fraction = total == 0 ? 0.0 : Double(rented) / Double(total)
        return ZStack {
            Circle().stroke(.white.opacity(0.13), lineWidth: 9)
            Circle().trim(from: 0, to: CGFloat(fraction))
                .stroke(lavender, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90)).opacity(rented == 0 ? 0 : 1)
            VStack(spacing: 1) {
                Text(total == 0 ? "—" : fraction.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(.title2, design: .rounded, weight: .bold)).monospacedDigit()
                    .minimumScaleFactor(0.65).lineLimit(1)
                Text("в аренде").font(.caption2).foregroundStyle(.white.opacity(0.82))
            }.padding(8)
        }.frame(width: dialSize, height: dialSize)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("В аренде \(rented) из \(total)")
    }

    private func legend(_ rented: Int, _ free: Int, _ parked: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            legendRow("В аренде", rented, lavender)
            legendRow("Свободны", free, sky)
            legendRow("Недоступны", parked, parkedColor)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func legendRow(_ title: String, _ count: Int, _ color: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).font(.subheadline)
            Spacer(minLength: 4)
            Text(count.formatted()).font(.headline).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private var serviceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Ближайшее ТО").font(.title3.bold())
                Spacer()
                if report.serviceDue.count > 2 {
                    NavigationLink("Все ТО") { ServiceView() }.font(.subheadline.weight(.medium))
                }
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
                                    .foregroundStyle(DMSColor.accent).accessibilityHidden(true)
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
                GarageGrid(cars: Array(report.garageCars.prefix(4)), report: report)
            } else {
                Text("В гараже пока нет машин.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var paymentsShortcut: some View {
        Button(action: openPayments) {
            HStack {
                Label("Таблица оплат", systemImage: "calendar")
                Spacer()
                chevron
            }.font(.headline).padding(16).frame(maxWidth: .infinity)
                .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.foregroundStyle(DMSColor.accent)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            .foregroundStyle(.secondary).accessibilityHidden(true)
    }
}
