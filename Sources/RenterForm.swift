import SwiftUI
import PhotosUI
import CoreTransferable
import QuickLook
import UniformTypeIdentifiers

extension RenterUpload: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { file in
            try Self.read(file.file)
        }
    }
}

@MainActor
private final class RenterFormState: ObservableObject {
    @Published var draft = NewRenter()
    @Published var pickingFile = false
    @Published var pickingPhoto = false
    @Published var photo: PhotosPickerItem?
    @Published var processing = false
    @Published var error: String?
    var kind: RenterDocumentKind = .identity

    func load(_ kind: RenterDocumentKind, operation: @escaping () async throws -> RenterUpload) {
        processing = true
        error = nil
        Task {
            defer { processing = false }
            do { draft.uploads[kind] = try await operation() }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct RenterForm: View {
    @EnvironmentObject private var store: FleetStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = RenterFormState()
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("ФИО", text: $form.draft.name).textContentType(.name)
                        .textInputAutocapitalization(.words)
                    TextField("ИИН (12 цифр)", text: $form.draft.iin).keyboardType(.numberPad)
                        .autocorrectionDisabled().privacySensitive()
                } header: { Text("Личные данные") }
                  footer: {
                      Text(store.source == .demo
                           ? "Обязательно только ФИО. Карточка сохранится в вашем рабочем автопарке."
                           : "Обязательно только ФИО.")
                  }
                Section("Контакты") {
                    TextField("Номер телефона", text: $form.draft.phone)
                        .keyboardType(.phonePad).textContentType(.telephoneNumber)
                    TextField("Адрес проживания", text: $form.draft.address, axis: .vertical)
                        .textContentType(.fullStreetAddress)
                    TextField("Телефон близкого человека", text: $form.draft.relativePhone)
                        .keyboardType(.phonePad)
                }
                Section {
                    ForEach(RenterDocumentKind.allCases, id: \.self) { kind in
                        Menu {
                            Button("Выбрать из Фото", systemImage: "photo") {
                                form.kind = kind
                                form.pickingPhoto = true
                            }
                            Button("Выбрать из Файлов", systemImage: "folder") {
                                form.kind = kind
                                form.pickingFile = true
                            }
                            if form.draft.uploads[kind] != nil {
                                Button("Убрать вложение", systemImage: "minus.circle", role: .destructive) {
                                    form.draft.uploads[kind] = nil
                                }
                            }
                        } label: {
                            HStack {
                                Text(kind.title).foregroundStyle(.primary)
                                Spacer()
                                if let file = form.draft.uploads[kind] {
                                    Label(file.fileExtension.uppercased(), systemImage: "checkmark.circle.fill")
                                } else {
                                    Image(systemName: "paperclip")
                                }
                            }
                        }
                        .accessibilityValue(form.draft.uploads[kind] == nil ? "Прикрепить" : "Прикреплено")
                    }
                } header: { Text("Документы") }
                  footer: { Text("Фото или PDF, до 25 МБ на документ.") }
                Section("Примечание") {
                    TextField("Примечание", text: $form.draft.notes, axis: .vertical).lineLimit(2...6)
                }
                if form.processing { ProgressView("Подготавливаем документ…") }
            }
            .disabled(form.processing || store.busy)
            .navigationTitle("Новый арендатор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }.disabled(store.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        Task {
                            do {
                                try await store.addRenter(form.draft)
                                onSave()
                                dismiss()
                            } catch { form.error = error.localizedDescription }
                        }
                    }
                    .disabled(form.draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || form.processing || store.busy)
                }
            }
            .interactiveDismissDisabled(store.busy)
            .fileImporter(isPresented: $form.pickingFile, allowedContentTypes: [.image, .pdf]) { result in
                do {
                    let url = try result.get()
                    form.load(form.kind) { try await Task.detached { try RenterUpload.read(url) }.value }
                } catch {
                    if (error as NSError).code != NSUserCancelledError { form.error = error.localizedDescription }
                }
            }
            .photosPicker(isPresented: $form.pickingPhoto, selection: $form.photo, matching: .images)
            .onChange(of: form.photo) { _, item in
                guard let item else { return }
                form.photo = nil
                form.load(form.kind) {
                    guard let file = try await item.loadTransferable(type: RenterUpload.self)
                    else { throw RenterError.unsupportedFile }
                    return file
                }
            }
            .alert("Не удалось выполнить действие", isPresented: Binding(
                get: { form.error != nil }, set: { if !$0 { form.error = nil } }
            )) {
                Button("ОК") { form.error = nil }
            } message: { Text(form.error ?? "") }
        }
    }
}

@MainActor
private final class RenterDocumentPreview: ObservableObject {
    @Published var url: URL?
}

struct LocalRenterDetail: View {
    @EnvironmentObject private var store: FleetStore
    @StateObject private var preview = RenterDocumentPreview()
    let profile: RenterProfile

    var body: some View {
        List {
            Section("Личные данные") {
                field("ФИО", profile.name)
                field("ИИН", profile.iin)
            }
            if !profile.phone.isEmpty || !profile.address.isEmpty || !profile.relativePhone.isEmpty {
                Section("Контакты") {
                    field("Номер телефона", profile.phone)
                    field("Адрес проживания", profile.address)
                    field("Телефон близкого человека", profile.relativePhone)
                }
            }
            if !profile.documents.isEmpty {
                Section("Документы") {
                    ForEach(RenterDocumentKind.allCases, id: \.self) { kind in
                        if let url = store.documentURL(for: profile, kind: kind) {
                            Button { preview.url = url } label: { Label(kind.title, systemImage: "doc") }
                        }
                    }
                }
            }
            if !profile.notes.isEmpty { Section("Примечание") { Text(profile.notes).textSelection(.enabled) } }
        }
        .dmsList()
        .privacySensitive()
        .navigationTitle(profile.name)
        .navigationBarTitleDisplayMode(.inline)
        .quickLookPreview($preview.url)
    }

    @ViewBuilder
    private func field(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).textSelection(.enabled)
            }
        }
    }
}
