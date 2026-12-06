import Foundation

struct CaptureFile: Identifiable {
    let url: URL
    let modified: Date

    var id: URL { url }
    var name: String { url.lastPathComponent }
}

final class LocalJournal {
    private let handle: FileHandle
    private let encoder = JSONLinesEncoder()
    let url: URL

    init(sessionID: UUID) throws {
        let folder = try Self.folder(.applicationSupportDirectory, named: "Captures")
        let id = sessionID.uuidString.lowercased()
        url = folder.appendingPathComponent("location-\(id).jsonl")
        try Data().write(to: url, options: [.withoutOverwriting, .completeFileProtection])
        handle = try FileHandle(forWritingTo: url)
    }

    func append(_ record: DiagnosticRecord, flush: Bool) throws {
        try handle.write(contentsOf: encoder.encode(record))
        if flush { try handle.synchronize() }
    }

    func close() throws {
        try handle.close()
    }

    static func savedCaptures() throws -> [CaptureFile] {
        let manager = FileManager.default
        let folder = try Self.folder(.applicationSupportDirectory, named: "Captures")
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey]
        let urls = try manager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles
        )
        return try urls.compactMap { url -> CaptureFile? in
            guard url.pathExtension == "jsonl" else { return nil }
            let values = try url.resourceValues(forKeys: keys)
            guard values.isRegularFile == true, let size = values.fileSize, size > 0,
                  let modified = values.contentModificationDate else { return nil }
            return CaptureFile(url: url, modified: modified)
        }.sorted { $0.modified > $1.modified }
    }

    static func export(_ capture: CaptureFile) throws -> URL {
        let folder = try Self.folder(.documentDirectory, named: "JSONL")
        let destination = folder.appendingPathComponent(capture.name)
        let bytes = try Data(contentsOf: capture.url)
        try bytes.write(to: destination, options: [.atomic, .completeFileProtection])
        return destination
    }

    private static func folder(_ directory: FileManager.SearchPathDirectory, named name: String) throws -> URL {
        let manager = FileManager.default
        let parent = try manager.url(for: directory, in: .userDomainMask, appropriateFor: nil, create: true)
        var folder = parent.appendingPathComponent(name, isDirectory: true)
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        return folder
    }
}
