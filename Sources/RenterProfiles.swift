import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum RenterDocumentKind: String, Codable, CaseIterable {
    case identity, drivingLicence

    var title: String {
        self == .identity ? "Удостоверение личности" : "Водительские права"
    }
}

enum RenterError: LocalizedError {
    case name, iin, phone, relativePhone, duplicate, unsupportedFile, oversizedFile

    var errorDescription: String? {
        switch self {
        case .name: return "Введите ФИО арендатора."
        case .iin: return "ИИН должен состоять из 12 цифр."
        case .phone: return "Проверьте номер телефона арендатора."
        case .relativePhone: return "Проверьте номер телефона близкого человека."
        case .duplicate: return "Такой арендатор уже сохранён. Проверьте ИИН."
        case .unsupportedFile: return "Выберите изображение или PDF, которое можно открыть."
        case .oversizedFile: return "Документ больше 25 МБ. Выберите файл меньшего размера."
        }
    }
}

struct RenterUpload {
    let bytes: Data
    let fileExtension: String

    static func read(_ url: URL) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let limit = 25 * 1024 * 1024
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true else { throw RenterError.unsupportedFile }
        guard (info.fileSize ?? 0) <= limit else { throw RenterError.oversizedFile }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let bytes = try handle.read(upToCount: limit + 1) ?? Data()
        guard bytes.count <= limit else { throw RenterError.oversizedFile }
        if bytes.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: bytes as CFData),
           CGPDFDocument(provider) != nil {
            return Self(bytes: bytes, fileExtension: "pdf")
        }
        if let image = CGImageSourceCreateWithData(bytes as CFData, nil),
           CGImageSourceGetCount(image) > 0, let id = CGImageSourceGetType(image),
           let ext = UTType(id as String)?.preferredFilenameExtension,
           let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
           (properties[kCGImagePropertyPixelWidth] as? Int ?? 0) > 0 {
            return Self(bytes: bytes, fileExtension: ext)
        }
        throw RenterError.unsupportedFile
    }
}

struct NewRenter {
    let id = UUID()
    var name = ""
    var iin = ""
    var phone = ""
    var address = ""
    var relativePhone = ""
    var notes = ""
    var uploads: [RenterDocumentKind: RenterUpload] = [:]

    func profile() throws -> RenterProfile {
        func clean(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
        func validPhone(_ value: String) -> Bool {
            value.isEmpty || ((7...15).contains(value.filter(\.isNumber).count)
                && value.allSatisfy { ($0.isASCII && $0.isNumber) || "+()-".contains($0) || $0.isWhitespace })
        }
        let name = clean(name), iin = clean(iin), phone = clean(phone), relative = clean(relativePhone)
        guard !name.isEmpty else { throw RenterError.name }
        guard iin.isEmpty || (iin.count == 12 && iin.allSatisfy { $0.isASCII && $0.isNumber }) else { throw RenterError.iin }
        guard validPhone(phone) else { throw RenterError.phone }
        guard validPhone(relative) else { throw RenterError.relativePhone }
        return RenterProfile(id: id, name: name, iin: iin, phone: phone, address: clean(address),
                             relativePhone: relative, notes: clean(notes), documents: uploads.mapValues(\.fileExtension))
    }
}

struct RenterProfile: Codable, Equatable {
    let id: UUID
    let name, iin, phone, address, relativePhone, notes: String
    let documents: [RenterDocumentKind: String]

    var renter: Renter { Renter(id: id.uuidString.lowercased(), name: name, phone: phone, notes: notes) }

    func document(_ kind: RenterDocumentKind, in directory: URL) -> URL? {
        guard let ext = documents[kind], !ext.isEmpty, ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return directory.appendingPathComponent(kind.rawValue).appendingPathExtension(ext)
    }
}

actor LocalRenterFiles {
    static let shared = LocalRenterFiles()

    func read(at root: URL) throws -> [RenterProfile] {
        let folders: [URL]
        do { folders = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        var profiles: [RenterProfile] = []
        for folder in folders {
            let key = folder.lastPathComponent
            if key.hasPrefix(".pending-"), UUID(uuidString: String(key.dropFirst(9))) != nil {
                // An interrupted save never becomes visible in the directory.
                try FileManager.default.removeItem(at: folder)
            } else if let id = UUID(uuidString: key) {
                let bytes = try Data(contentsOf: folder.appendingPathComponent("profile.json"))
                let profile = try JSONDecoder().decode(RenterProfile.self, from: bytes)
                guard profile.id == id else { throw CocoaError(.fileReadCorruptFile) }
                profiles.append(profile)
            }
        }
        return profiles
    }

    func add(_ draft: NewRenter, profile: RenterProfile, at root: URL) throws -> [RenterProfile] {
        let fm = FileManager.default
        var root = root
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try root.setResourceValues(flags)
        var profiles = try read(at: root)
        let folder = root.appendingPathComponent(profile.id.uuidString.lowercased(), isDirectory: true)
        if let previous = profiles.first(where: { $0.id == profile.id }) {
            guard previous == profile else { throw RenterError.duplicate }
            for (kind, upload) in draft.uploads {
                guard let url = previous.document(kind, in: folder), try Data(contentsOf: url) == upload.bytes else { throw RenterError.duplicate }
            }
            return profiles
        }
        guard profile.iin.isEmpty || !profiles.contains(where: { $0.iin == profile.iin }) else { throw RenterError.duplicate }
        let staging = root.appendingPathComponent(".pending-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { if fm.fileExists(atPath: staging.path) { try? fm.removeItem(at: staging) } }
        for (kind, upload) in draft.uploads {
            guard let url = profile.document(kind, in: staging) else { throw RenterError.unsupportedFile }
            #if os(iOS)
            try upload.bytes.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try upload.bytes.write(to: url, options: .atomic)
            #endif
        }
        try FleetIO.persist(profile, at: staging.appendingPathComponent("profile.json"))
        try fm.moveItem(at: staging, to: folder)
        profiles.append(profile)
        return profiles
    }
}
