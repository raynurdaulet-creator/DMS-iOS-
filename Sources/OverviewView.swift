import SwiftUI

struct OverviewView: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let openGarage: () -> Void

    var body: some View {
        let report = store.report
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                utilization(report)
                let columns = typeSize.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 152), spacing: 12)]
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    metric("Поступления за месяц", value: report.money(report.monthReceipts), symbol: "arrow.down.left")
                    metric("Долг по арендам", value: report.money(report.totalDebt), symbol: "clock")
                }
                HStack {
                    Text("Гараж").font(.title2.bold())
                    Spacer()
                    if !report.state.cars.isEmpty {
                        Button("Все авто", action: openGarage).font(.subheadline.weight(.semibold))
                    }
                }
                if report.state.cars.isEmpty {
                    ContentUnavailableView("В гараже пока пусто", systemImage: "car.side")
                        .dmsCard()
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(report.state.cars.prefix(3).enumerated()), id: \.element.id) { index, car in
                            if index > 0 { Divider().padding(.vertical, 6) }
                            NavigationLink {
                                VehicleView(carID: car.id)
                            } label: {
                                HStack { CarRow(car: car, status: report.status(of: car)); chevron }
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.dmsCard()
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(DMSColor.screen)
        .navigationTitle("DMS")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Label(store.source.title, systemImage: store.source == .device ? "car.side" : store.source == .demo ? "circle.dotted" : store.source == .file ? "doc" : "arrow.triangle.2.circlepath")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            .foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    private func utilization(_ report: FleetReport) -> some View {
        let count = report.state.cars.count
        let rented = report.activeByCar.count
        let free = report.state.cars.filter { report.status(of: $0) == .available }.count
        let parked = count - rented - free
        return VStack(alignment: .leading, spacing: 12) {
            Text("Автомобили в аренде").font(.headline).foregroundStyle(.white.opacity(0.92))
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(rented.formatted()).font(.system(.largeTitle, design: .rounded, weight: .bold)).monospacedDigit()
                Text("из \(count)").font(.title3).foregroundStyle(.white.opacity(0.78))
            }.accessibilityElement(children: .combine)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.20))
                    Capsule().fill(Color(red: 0.56, green: 0.81, blue: 1))
                        .frame(width: count == 0 ? 0 : proxy.size.width * CGFloat(rented) / CGFloat(count))
                }
            }.frame(height: 6).accessibilityHidden(true)
            Text("Свободно \(free)  ·  Недоступно \(parked)").font(.subheadline).foregroundStyle(.white.opacity(0.90))
        }
        .foregroundStyle(.white).padding(23)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Color(red: 0.06, green: 0.15, blue: 0.31),
                                              Color(red: 0.10, green: 0.29, blue: 0.53)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func metric(_ title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.subheadline.weight(.bold)).foregroundStyle(DMSColor.accent)
                .accessibilityHidden(true)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.bold()).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }.dmsCard().accessibilityElement(children: .combine)
    }
}
