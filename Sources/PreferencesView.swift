import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ImportSheet: ObservableObject {
    @Published var isPresented = false
}

struct PreferencesView: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var picker = ImportSheet()
    @Binding var theme: String

    var body: some View {
        Form {
            Section("Оформление") {
                Picker(selection: $theme) {
                    Text("Системная").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                } label: { Label("Тема", systemImage: "circle.lefthalf.filled") }
                .pickerStyle(.navigationLink)
            }.listRowBackground(DMSColor.surface)
            Section {
                LabeledContent("Источник", value: store.source.title)
                if store.source == .file || store.source == .server, let saved = store.saved {
                    LabeledContent("Снимок сохранён", value: saved.date.formatted(date: .abbreviated, time: .shortened))
                }
                if store.saved != nil, store.source != .demo {
                    NavigationLink { ImportRecordsView() } label: {
                        Label("Все записи автопарка", systemImage: "list.bullet.rectangle")
                    }
                }
                Button { picker.isPresented = true } label: { Label("Импортировать ZIP или JSON", systemImage: "doc.badge.plus") }
                if store.source != .demo {
                    Button("Показать демоданные") { store.showDemo() }
                } else if store.saved != nil {
                    Button("Открыть сохранённые данные") { Task { await store.showSaved() } }
                }
            } header: { Text("Данные автопарка") }
              footer: { Text("Выберите ZIP с экспортом сайта или файл autopark-…json. Все записи доступны на этом устройстве без интернета.") }
              .disabled(store.busy).listRowBackground(DMSColor.surface)
            Section {
                TextField("https://адрес-сайта.kz", text: $store.serverAddress)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityLabel("Адрес сервера")
                Button { Task { await store.refresh() } } label: {
                    Label("Загрузить с сервера", systemImage: "arrow.triangle.2.circlepath")
                }.disabled(store.serverAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } header: { Text("Сервер") }
              footer: { Text("DMS читает данные через /api/state. Для сайта с входом через ChatGPT используйте импорт JSON.") }
              .disabled(store.busy).listRowBackground(DMSColor.surface)
            if store.busy {
                ProgressView("Открываем данные…").listRowBackground(DMSColor.surface)
            }
            if let problem = store.problem {
                Label(problem, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(DMSColor.amber).listRowBackground(DMSColor.surface)
            }
            Section {
                LabeledContent("DMS", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
            }.listRowBackground(DMSColor.surface)
        }
        .scrollContentBackground(.hidden).background(DMSColor.screen)
        .navigationTitle("Настройки")
        .fileImporter(isPresented: $picker.isPresented, allowedContentTypes: [.zip, .json], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { Task { await store.importFile(url) } }
            case .failure(let error): store.showImportError(error)
            }
        }
    }
}
