import Foundation
import ImageIO
import CoreGraphics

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

// Keep only the two names below Documents/Local. The sandbox prefix can
// change across launches, or be spelled /var and /private/var in one run.
enum LocalCover {
    static func address(for file: URL) -> String? {
        let book = file.deletingLastPathComponent().lastPathComponent
        guard !book.isEmpty, !file.lastPathComponent.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = "aidoku-image"
        parts.host = ""
        parts.path = "/Local/\(book)/\(file.lastPathComponent)"
        return parts.url?.absoluteString
    }

    static func file(for address: URL, documents: URL) -> URL? {
        guard address.scheme == "aidoku-image", (address.host ?? "").isEmpty,
              let parts = URLComponents(url: address, resolvingAgainstBaseURL: false) else { return nil }
        let names = parts.path.split(separator: "/").map { String($0) }
        guard names.count == 3, names[0] == "Local",
              !names.contains("."), !names.contains(".."),
              (names[2] as NSString).deletingPathExtension.lowercased() == "cover",
              LocalImageFolder.extensions.contains((names[2] as NSString).pathExtension.lowercased()) else { return nil }
        return documents.appendingPathComponent("Local", isDirectory: true)
            .appendingPathComponent(names[1], isDirectory: true)
            .appendingPathComponent(names[2], isDirectory: false)
    }

    static func find(in folder: URL, current: String? = nil) -> String? {
        let files = try? LocalImageFolder.entries(in: folder)
        guard let files else { return current }
        let candidates = files.filter {
            LocalImageFolder.isPage($0) && $0.deletingPathExtension().lastPathComponent.lowercased() == "cover"
        }
        // Preserve an explicitly selected cover (including cover.png).
        if let current, let url = URL(string: current) {
            if let matching = candidates.first(where: { $0.lastPathComponent == url.lastPathComponent }),
               url.isFileURL || url.scheme == "aidoku-image" {
                return address(for: matching)
            }
            if !url.isFileURL && url.scheme != "aidoku-image" && url.scheme != nil { return current }
            if url.scheme == "aidoku-image" && url.path.hasPrefix("/Covers/") { return current }
        }
        let best = candidates.first { $0.lastPathComponent == "cover.jpg" }
            ?? candidates.first { $0.lastPathComponent.lowercased() == "cover.jpg" }
            ?? candidates.sorted(by: LocalImageFolder.ordered).first
        guard let best else { return current }
        return address(for: best)
    }
}

extension LocalCover {
    static func thumbnail(_ file: URL, pixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

// Logical database paths stay relative even when the Files provider changes its mount point.
enum OfflinePaths {
    static func defaultRoot(in documents: URL) throws -> URL {
        let folders = try FileManager.default.contentsOfDirectory(
            at: documents, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
        )
        if let existing = folders.first(where: { $0.lastPathComponent == "Local" }) ??
            folders.first(where: { $0.lastPathComponent.lowercased() == "local" }) {
            return existing
        }
        let root = documents.appendingPathComponent("Local", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func resolve(_ path: String, root: URL) -> URL? {
        let names = path.split(separator: "/").map(String.init)
        guard names.count == 3, names[0] == "Local", !names.contains("."), !names.contains("..") else { return nil }
        return root.appendingPathComponent(names[1], isDirectory: true).appendingPathComponent(names[2])
    }

    static func cover(_ address: URL, root: URL) -> URL? {
        guard let checked = LocalCover.file(for: address, documents: root.deletingLastPathComponent()) else { return nil }
        return root.appendingPathComponent(checked.deletingLastPathComponent().lastPathComponent, isDirectory: true)
            .appendingPathComponent(checked.lastPathComponent, isDirectory: false)
    }
}
