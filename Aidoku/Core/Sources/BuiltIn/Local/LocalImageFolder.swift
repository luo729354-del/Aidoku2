import Foundation
import ImageIO
import CoreGraphics

enum LocalImageFolder {
    // AVIF decoding through ImageIO is only available from iOS 16 / macOS 13; JPEG XL is not
    // decodable by ImageIO at all, so keep it out to avoid indexing pages that cannot be shown.
    static let extensions: Set<String> = {
        var values: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "heic"]
        if #available(iOS 16.0, macOS 13.0, *) {
            values.insert("avif")
        }
        return values
    }()

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var message = "\(ns.localizedDescription) [\(ns.domain) \(ns.code)]"
        if let reason = ns.localizedFailureReason { message += " " + reason }
        if let cause = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            message += " · \(cause.localizedDescription) [\(cause.domain) \(cause.code)]"
        }
        return message
    }

    // Shallow listing only. Keep provider URLs and avoid rebuilding them from decoded paths.
    // A missing resource property on one sibling must not abort the entire directory.
    private static func list(_ folder: URL, prefetch: Bool = true) throws -> [URL] {
        let fm = FileManager.default
        do {
            return try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: prefetch ? [
                .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey
            ] : [], options: .skipsHiddenFiles)
        } catch {
            return try fm.contentsOfDirectory(atPath: folder.path)
                .filter { !$0.hasPrefix(".") }
                .map { folder.appendingPathComponent($0, isDirectory: false) }
        }
    }

    private static func checked(_ url: URL) throws -> URL? {
        let directory: Bool
        if let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]),
           values.isSymbolicLink == false, values.isDirectory == true || values.isRegularFile == true {
            directory = values.isDirectory == true
        } else {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let kind = attributes[.type] as? FileAttributeType,
                  kind == .typeDirectory || kind == .typeRegular else { return nil }
            directory = kind == .typeDirectory
        }
        if directory == url.hasDirectoryPath { return url }
        return url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent, isDirectory: directory)
    }

    static func entries(in folder: URL, onError: (URL, Error) -> Void = { _, _ in }) throws -> [URL] {
        try list(folder).compactMap { url -> URL? in
            do { return try checked(url) }
            catch { onError(url, error); return nil }
        }
    }

    static func isPage(_ file: URL) -> Bool {
        extensions.contains(file.pathExtension.lowercased()) && !file.hasDirectoryPath
    }

    static func ordered(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
    }

    private static func pageFiles(in folder: URL, firstOnly: Bool) throws -> [URL] {
        var files = [URL]()
        var failure: Error?
        for url in try list(folder, prefetch: !firstOnly) where extensions.contains(url.pathExtension.lowercased()) {
            do {
                guard let file = try checked(url), isPage(file) else { continue }
                if firstOnly { return [file] }
                files.append(file)
            } catch { failure = error }
        }
        if files.isEmpty, let failure { throw failure }
        return files.sorted(by: ordered)
    }

    static func pages(in folder: URL) throws -> [URL] {
        try pageFiles(in: folder, firstOnly: false)
    }

    // Retry both empty and failed probes through the reader's full listing.
    // Rebuild the chapter URL as the reader does, avoiding cached entry metadata.
    static func hasPage(in folder: URL, probe: (URL) throws -> Bool) throws -> Bool {
        var initialError: Error?
        do {
            if try probe(folder) { return true }
        } catch { initialError = error }
        let fresh = folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent)
        if try !pages(in: fresh).isEmpty { return true }
        if let initialError { throw initialError }
        return false
    }

    private static func hasPage(in folder: URL) throws -> Bool {
        try hasPage(in: folder) { try !pageFiles(in: $0, firstOnly: true).isEmpty }
    }

    struct ChapterScan {
        var files = [URL]()
        var issues = [String]()
    }

    static func scan(_ items: [URL], archives: Set<String>,
                     archiveOK: (URL) throws -> Bool) -> ChapterScan {
        var result = ChapterScan()
        for item in items {
            let name = item.lastPathComponent
            do {
                if item.hasDirectoryPath {
                    guard try hasPage(in: item) else {
                        result.issues.append(name + "：未找到支持的图片")
                        continue
                    }
                } else {
                    guard archives.contains(item.pathExtension.lowercased()) else { continue }
                    guard try archiveOK(item) else {
                        result.issues.append(name + "：压缩包中没有可读页面")
                        continue
                    }
                }
                result.files.append(item)
            } catch {
                result.issues.append(name + "：" + describe(error))
            }
        }
        result.files.sort(by: ordered)
        return result
    }

    static func chapters(in folder: URL, archives: Set<String>) throws -> [URL] {
        scan(try entries(in: folder), archives: archives, archiveOK: { _ in true }).files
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
        return find(files: files, current: current)
    }

    static func find(files: [URL], current: String? = nil) -> String? {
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
    // The currently selected root, kept in sync with OfflineShelf so cover resolution can be
    // done synchronously from any thread (SwiftUI image views, URL helpers, reader utilities).
    private final class RootStorage: @unchecked Sendable {
        private let lock = NSLock()
        private var value: URL?

        func get() -> URL? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }

        func set(_ url: URL?) {
            lock.lock()
            value = url
            lock.unlock()
        }
    }

    private static let rootStorage = RootStorage()

    static var currentRoot: URL {
        get {
            rootStorage.get() ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Local", isDirectory: true)
        }
        set { rootStorage.set(newValue) }
    }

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
