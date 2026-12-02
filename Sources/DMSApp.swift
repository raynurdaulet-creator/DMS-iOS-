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
            NavigationStack { ServiceView() }
                .tabItem { Label("ТО", systemImage: "wrench.and.screwdriver") }.tag(3)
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
            Text(status.rawValue).foregroundStyle(.secondary)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.subheadline)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var symbol: String {
        switch status {
        case .rented: return "key.fill"
        case .available: return "checkmark.circle.fill"
        case .unavailable: return "pause.circle.fill"
        }
    }

    private var color: Color {
        switch status {
        case .rented: return DMSColor.accent
        case .available: return DMSColor.green
        case .unavailable: return DMSColor.amber
        }
    }
}

struct CarRow: View {
    let car: Car
    let status: CarStatus
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) { identity; StatusLabel(status: status) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { identity.fixedSize(); Spacer(minLength: 8); StatusLabel(status: status) }
                    VStack(alignment: .leading, spacing: 6) { identity; StatusLabel(status: status) }
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(car.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
            Text(car.plate).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
