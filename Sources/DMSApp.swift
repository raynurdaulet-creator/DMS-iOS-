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

struct DMSRoot: View {
    @SceneStorage("dms.tab") private var tab = 0
    @Binding var theme: String

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { OverviewView(openGarage: { tab = 1 }) }
                .tabItem { Label("Обзор", systemImage: "square.grid.2x2") }.tag(0)
            NavigationStack { GarageView() }
                .tabItem { Label("Гараж", systemImage: "car.side") }.tag(1)
            NavigationStack { PaymentsView() }
                .tabItem { Label("Оплаты", systemImage: "wallet.bifold") }.tag(2)
            NavigationStack { ServiceView() }
                .tabItem { Label("ТО", systemImage: "wrench.and.screwdriver") }.tag(3)
            NavigationStack { PreferencesView(theme: $theme) }
                .tabItem { Label("Ещё", systemImage: "slider.horizontal.3") }.tag(4)
        }
    }
}

enum DMSColor {
    private static func adaptive(_ day: UInt32, _ night: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? night : day
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }
    static let accent = adaptive(0x2154AE, 0x8FB7FF)
    static let screen = adaptive(0xF2F5FA, 0x0A1220)
    static let surface = adaptive(0xFFFFFF, 0x152235)
    static let tint = adaptive(0xE9F0FC, 0x21344E)
    static let green = adaptive(0x087452, 0x72D9AA)
    static let amber = adaptive(0x895110, 0xFFC47D)
}

extension View {
    func dmsCard() -> some View {
        padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(DMSColor.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    func dmsList() -> some View {
        listStyle(.insetGrouped).scrollContentBackground(.hidden).background(DMSColor.screen)
    }
}

struct StatusLabel: View {
    let status: CarStatus
    var body: some View {
        let color = status == .rented ? DMSColor.accent : status == .available ? DMSColor.green : DMSColor.amber
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(status.rawValue)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(color)
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct CarRow: View {
    let car: Car
    let status: CarStatus
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { identity; Spacer(minLength: 8); StatusLabel(status: status) }
            VStack(alignment: .leading, spacing: 8) { identity; StatusLabel(status: status) }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var identity: some View {
        HStack(spacing: 12) {
            Image(systemName: "car.side.fill")
                .font(.system(size: 19, weight: .medium)).foregroundStyle(DMSColor.accent)
                .frame(width: 42, height: 42)
                .background(DMSColor.tint, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(car.name).font(.headline).foregroundStyle(.primary)
                Text(car.plate).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
    }
}
