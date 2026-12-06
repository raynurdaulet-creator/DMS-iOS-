import SwiftUI

@main
struct DMSApp: App {
    @StateObject private var store = FleetStore()
    @AppStorage("theme") private var theme = "system"
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                if store.restoring {
                    ProgressView("Открываем автопарк…")
                } else {
                    DMSRoot(theme: $theme)
                }
            }
            .environmentObject(store)
            .preferredColorScheme(theme == "light" ? .light : theme == "dark" ? .dark : nil)
            .tint(DMSColor.accent)
            .task { await store.restore() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await store.updateDay() } }
            }
        }
    }
}

enum PaymentDestination: Hashable {
    case history
    case vehicle(String)
}

@MainActor
private final class TabNavigation: ObservableObject {
    @Published var garage: [String] = []
    @Published var payments: [PaymentDestination] = []
}

struct DMSRoot: View {
    @StateObject private var navigation = TabNavigation()
    @SceneStorage("dms.tab") private var tab = 0
    @Binding var theme: String

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                OverviewView(openGarage: {
                    navigation.garage.removeAll()
                    tab = 1
                }, openPayments: {
                    navigation.payments.removeAll()
                    tab = 2
                })
            }
                .tabItem { Label("Обзор", systemImage: "square.grid.2x2") }.tag(0)
            NavigationStack(path: $navigation.garage) {
                GarageView().navigationDestination(for: String.self) { VehicleView(carID: $0) }
            }
                .tabItem { Label("Гараж", systemImage: "car.side") }.tag(1)
            NavigationStack(path: $navigation.payments) {
                PaymentsView().navigationDestination(for: PaymentDestination.self) { destination in
                    switch destination {
                    case .history: PaymentHistoryView()
                    case .vehicle(let id): VehicleView(carID: id)
                    }
                }
            }
                .tabItem { Label("Оплаты", systemImage: "wallet.bifold") }.tag(2)
            NavigationStack { RentersView() }
                .tabItem { Label("Арендаторы", systemImage: "person.2") }.tag(3)
            NavigationStack { PreferencesView(theme: $theme) }
                .tabItem { Label("Ещё", systemImage: "ellipsis") }.tag(4)
        }
    }
}

enum DMSColor {
    static let accent = Color(uiColor: .systemBlue)
    static let screen = Color(uiColor: .systemGroupedBackground)
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    static let tint = accent.opacity(0.10)
    static let green = Color(uiColor: .systemGreen)
    static let amber = Color(uiColor: .systemOrange)
}

extension View {
    func dmsList() -> some View {
        listStyle(.insetGrouped)
    }
}

struct StatusLabel: View {
    let status: CarStatus
    var body: some View {
        Label {
            Text(status.rawValue).foregroundStyle(.primary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(status.indicatorColor)
        }
        .labelStyle(.titleAndIcon)
        .font(.headline)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var symbol: String {
        switch status {
        case .rented: return "key.fill"
        case .available: return "checkmark.circle.fill"
        case .unavailable: return "pause.circle.fill"
        }
    }

}

private extension CarStatus {
    var indicatorColor: Color {
        switch self {
        case .rented: return DMSColor.accent
        case .available: return DMSColor.green
        case .unavailable: return DMSColor.amber
        }
    }
}

struct GarageGrid: View {
    let cars: [Car]
    let report: FleetReport
    var fleetAccent: Color? = nil
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var widthClass

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        if widthClass == .regular { return [GridItem(.adaptive(minimum: 165), spacing: 12)] }
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2)
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(cars) { car in
                NavigationLink(value: car.id) {
                    GarageCard(car: car, status: report.status(of: car), fleetAccent: fleetAccent)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct GarageModelPhoto: View {
    let model: GarageModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LinearGradient(colors: [Color(white: 0.90), Color(white: 0.78)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(alignment: model == .fawT80 ? .leading : .center) {
                Image(model.rawValue).resizable().scaledToFill()
            }
            .clipped()
            .brightness(scheme == .dark ? -0.095 : 0)
            .accessibilityHidden(true)
    }
}

private struct GarageCard: View {
    let car: Car
    let status: CarStatus
    let fleetAccent: Color?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Color(uiColor: .tertiarySystemFill)
                .aspectRatio(fleetAccent == nil ? 1.14 : 1.65, contentMode: .fit)
                .overlay {
                    if let model = GarageModel(modelName: car.name) {
                        GarageModelPhoto(model: model)
                    } else {
                        Image(systemName: "car.side")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(.secondary)
                    }
                }
                .clipped()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(car.name).font(.headline).lineLimit(2)
                Text(car.plate).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 6) {
                    Circle().fill(status == .rented ? fleetAccent ?? status.indicatorColor : status.indicatorColor)
                        .frame(width: 7, height: 7)
                    Text(status.rawValue).font(.subheadline)
                }.padding(.top, 3)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.primary)
        .background(DMSColor.surface)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color(uiColor: .separator).opacity(0.26), lineWidth: 0.5) }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([car.name, car.plate, status.rawValue].joined(separator: ", "))
    }
}
