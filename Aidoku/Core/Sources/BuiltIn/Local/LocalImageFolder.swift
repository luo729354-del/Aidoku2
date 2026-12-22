import Foundation

enum LocalImageFolder {
    static let extensions = Set(["jpg", "jpeg", "png", "webp", "gif", "heic", "avif", "jxl"])

    static func entries(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey],
            options: .skipsHiddenFiles
        ).compactMap { url -> URL? in
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey])
            guard values.isSymbolicLink != true else { return nil }
            if values.isDirectory == true { return URL(fileURLWithPath: url.path, isDirectory: true) }
            return values.isRegularFile == true ? url : nil
        }
    }

    static func isPage(_ file: URL) -> Bool {
        extensions.contains(file.pathExtension.lowercased()) && !file.hasDirectoryPath
    }

    static func ordered(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
    }

    static func pages(in folder: URL) throws -> [URL] {
        try entries(in: folder).filter(isPage).sorted(by: ordered)
    }

    // Stop at the first page during library scans. Only list every page when reading.
    private static func hasPage(in folder: URL) throws -> Bool {
        var failure: Error?
        guard let files = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants],
            errorHandler: { _, error in
                failure = error
                return false
            }
        ) else {
            throw CocoaError(.fileReadUnknown)
        }
        for case let url as URL in files where isPage(url) {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if values.isRegularFile == true && values.isSymbolicLink != true { return true }
        }
        if let failure { throw failure }
        return false
    }

    static func chapters(in folder: URL, archives: Set<String>) throws -> [URL] {
        try entries(in: folder).filter { item in
            if item.hasDirectoryPath {
                return try hasPage(in: item)
            }
            return archives.contains(item.pathExtension.lowercased())
        }.sorted(by: ordered)
    }
}
