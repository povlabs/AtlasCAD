import Foundation

/// Part files in the app's Documents folder, which the Files app also shows.
struct PartLibrary {
    static let fileExtension = "atlascad"

    struct Item: Identifiable, Equatable {
        let url: URL
        let modified: Date
        var id: URL { url }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    let folder: URL

    init(folder: URL = .documentsDirectory) {
        self.folder = folder
    }

    /// Newest first.
    func items() -> [Item] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles)) ?? []
        return urls.filter { $0.pathExtension == Self.fileExtension }.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            return Item(url: url, modified: values?.contentModificationDate ?? .distantPast)
        }.sorted { $0.modified > $1.modified }
    }

    /// Creates an empty part under a name that is not taken.
    func create(named base: String) throws -> URL {
        let data = try PartDocument().encoded()
        for number in 1...10_000 {
            let name = number == 1 ? base : "\(base) \(number)"
            let url = folder.appendingPathComponent(name).appendingPathExtension(Self.fileExtension)
            do {
                try data.write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    func load(_ url: URL) throws -> (document: PartDocument, data: Data) {
        let data = try Data(contentsOf: url)
        return (try PartDocument(decoding: data), data)
    }

    /// Replaces the whole file in one step, so a crash leaves the old or the new
    /// version and never a mix. `known` is what the caller last read or wrote. If
    /// the file holds something else by now, it is left alone. A deleted file is
    /// written again. Checking and writing are one coordinated access, so other
    /// apps that coordinate, such as Files, cannot get in between. Returns the
    /// new content.
    @discardableResult
    func save(_ document: PartDocument, to url: URL, replacing known: Data?) throws -> Data {
        let data = try document.encoded()
        var refused: NSError?
        var outcome = Result<Void, Error>.success(())
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &refused) { url in
            outcome = Result {
                if FileManager.default.fileExists(atPath: url.path), try Data(contentsOf: url) != known {
                    throw SaveError.changedOutside
                }
                try data.write(to: url, options: .atomic)
            }
        }
        if let refused { throw refused }
        try outcome.get()
        return data
    }

    enum SaveError: LocalizedError {
        case changedOutside
        var errorDescription: String? {
            String(localized: "The file was changed outside AtlasCAD, so nothing was saved. Close the part and open it again.")
        }
    }

    func rename(_ url: URL, to name: String) throws -> URL {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !clean.isEmpty, !clean.hasPrefix(".") else { throw CocoaError(.fileWriteInvalidFileName) }
        let target = folder.appendingPathComponent(clean).appendingPathExtension(Self.fileExtension)
        guard target != url else { return url }
        // moveItem refuses to replace an existing file.
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    func delete(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}
