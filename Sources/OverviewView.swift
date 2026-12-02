import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var store: FleetStore
    let openGarage: () -> Void
    let openPayments: () -> Void

    var body: some View {
        let report = store.report
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Получено за месяц").font(.subheadline).foregroundStyle(.secondary)
                    Text(report.money(report.monthReceipts))
                        .font(.largeTitle.weight(.bold)).monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)

                LabeledContent("Долг по арендам") {
                    Text(report.money(report.totalDebt)).monospacedDigit().foregroundStyle(.primary)
                }
                Button(action: openPayments) {
                    Label("Открыть таблицу оплат", systemImage: "calendar")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } header: {
                Text(FleetDay.display(report.today))
            }

            Section {
                VStack(alignment: .leading, spacing: 12) {
                    LabeledContent("В аренде") {
                        Text("\(report.activeByCar.count) из \(report.state.cars.count)")
                            .font(.headline).monospacedDigit().foregroundStyle(.primary)
                    }
                    ProgressView(value: Double(report.activeByCar.count),
                                 total: Double(max(1, report.state.cars.count)))
                        .accessibilityHidden(true)
                    let free = report.state.cars.filter { report.status(of: $0) == .available }.count
                    let parked = report.state.cars.count - report.activeByCar.count - free
                    Text("Свободно \(free) · Недоступно \(parked)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 5)
                .accessibilityElement(children: .combine)
                ForEach(report.state.cars.prefix(3)) { car in
                    NavigationLink { VehicleView(carID: car.id) } label: {
                        CarRow(car: car, status: report.status(of: car))
                    }
                }
                Button(action: openGarage) {
                    Label("Открыть гараж", systemImage: "car.side")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } header: { Text("Автопарк") }
        }
        .dmsList()
        .navigationTitle("Обзор")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Text(store.source.title).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityLabel("Источник данных: " + store.source.title)
            }
        }
    }
}
