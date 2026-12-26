//
//  LocalFileManager.swift
//  Aidoku
//
//  Created by Skitty on 6/6/25.
//

import AidokuRunner
import CoreData
import Foundation
import ZIPFoundation

/// Manages local files stored in the documents directory for the local files source.
actor LocalFileManager {
    static let shared = LocalFileManager()

    static let allowedFileExtensions = Set(["cbz", "zip"])
    static let allowedImageExtensions = LocalImageFolder.extensions
    static let allowedTextExtensions = Set(["txt", "md"])
    static let allowedPageExtensions = allowedImageExtensions.union(allowedTextExtensions)

    private init() {}
}

extension LocalFileManager {
    /// Returns true when the archive can be opened and contains at least one allowed page entry.
    static func hasReadablePages(inArchiveAt url: URL) -> Bool {
        guard let archive = try? Archive(url: url, accessMode: .read) else { return false }
        return archive.contains { entry in
            let lastPathComponent = entry.path.lastPathComponent()
            guard !lastPathComponent.hasPrefix(".") else { return false }
            let ext = entry.path.pathExtension().lowercased()
            return Self.allowedPageExtensions.contains(ext)
        }
    }

    // get info about a file to be imported
    func loadImportFileInfo(url: URL) -> ImportFileInfo? {
        // if the given url comes from an imported file that isn't copied, we need to do this
        let accessGranted = url.startAccessingSecurityScopedResource()
        defer {
            if accessGranted { url.stopAccessingSecurityScopedResource() }
        }

        // ensure the file is one we can parse
        let pathExtension = url.pathExtension.lowercased()
        guard Self.allowedFileExtensions.contains(pathExtension) else {
            return nil
        }

        // read zip file
        let archive: Archive
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            return nil
        }

        // find image entries (pages)
        let pageEntries = archive
            .filter { entry in
                let lastPathComponent = entry.path.lastPathComponent()
                guard !lastPathComponent.hasPrefix(".") else {
                    return false
                }
                let ext = entry.path.pathExtension().lowercased()
                if ext == "txt" {
                    return !entry.path.hasSuffix("desc.txt")
                }
                return Self.allowedPageExtensions.contains(ext)
            }
            .sorted {
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            }

        guard !pageEntries.isEmpty else {
            return nil
        }

        // extract the first three images for preview
        let previewImages = pageEntries
            .filter { LocalFileManager.allowedImageExtensions.contains($0.path.lowercased()) }
            .prefix(3)
            .compactMap { entry -> PlatformImage? in
                var imageData = Data()
                do {
                    _ = try archive.extract(
                        entry,
                        consumer: { data in
                            imageData.append(data)
                        }
                    )
                    return PlatformImage(data: imageData)
                } catch {
                    return nil
                }
            }

        let fileType = switch pathExtension {
            case "cbz": LocalFileType.cbz
            case "zip": LocalFileType.zip
            default: LocalFileType.zip
        }

        return ImportFileInfo(
            url: url,
            previewImages: previewImages,
            name: url.lastPathComponent,
            pageCount: pageEntries.count,
            fileType: fileType,
            comicInfo: ComicInfo.load(from: url)
        )
    }
}

extension LocalFileManager {
    // fetch pages for a chapter from file system
    func fetchPages(mangaId: String, chapterId: String) async -> [AidokuRunner.Page] {
        guard let cbzPath = await LocalFileDataManager.shared.fetchChapterArchivePath(mangaId: mangaId, chapterId: chapterId)
        else { return [] }

        let root = await MainActor.run { OfflineShelf.shared.root }
        guard let archiveURL = OfflinePaths.resolve(cbzPath, root: root) else { return [] }
        if archiveURL.isDirectory {
            let images = (try? LocalImageFolder.pages(in: archiveURL)) ?? []
            return images.map { AidokuRunner.Page(content: .url(url: $0, context: nil)) }
        }
        return readPages(from: archiveURL)
    }

    // read pages from an archive file
    nonisolated func readPages(from archiveURL: URL) -> [AidokuRunner.Page] {
        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            LogManager.logger.error("Failed to read archive: \(error)")
            return []
        }

        var descriptionFiles: [Entry] = []

        var pages = archive
            .filter { entry in
                // ignore hidden files
                let lastPathComponent = entry.path.lastPathComponent()
                guard !lastPathComponent.hasPrefix(".") else {
                    return false
                }
                // ensure extension is allowed
                let ext = entry.path.pathExtension().lowercased()
                if ext == "txt" {
                    if entry.path.hasSuffix("desc.txt") {
                        descriptionFiles.append(entry)
                        return false
                    }
                    return true
                }
                return Self.allowedPageExtensions.contains(ext)
            }
            // sort by file name
            .sorted {
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            }
            .map { entry in
                AidokuRunner.Page(content: .zipFile(url: archiveURL, filePath: entry.path))
            }

        for entry in descriptionFiles {
            guard
                let index = entry.path
                    .lastPathComponent()
                    .split(separator: ".", maxSplits: 1)
                    .first
                    .flatMap({ Int($0) }),
                index > 0,
                index <= pages.count
            else { break }

            do {
                var descriptionData = Data()
                _ = try archive.extract(
                    entry,
                    consumer: { data in
                        descriptionData.append(data)
                    }
                )
                pages[index - 1].hasDescription = true
                pages[index - 1].description = String(data: descriptionData, encoding: .utf8)
            } catch {
                LogManager.logger.error("Failed to extract page description text from archive: \(error)")
                continue
            }
        }

        return pages
    }
}

extension LocalFileManager {
    // add a new file to the local files source
    // swiftlint:disable:next cyclomatic_complexity
    func uploadFile(
        from url: URL,
        // if the file already exists, skip uploading it to avoid duplicates
        skipUpload: Bool = false,
        // the (optional) manga id to add to
        mangaId: String? = nil,
        // optional metadata for new db objects:
        mangaCoverImage: PlatformImage? = nil,
        mangaName: String? = nil,
        mangaDescription: String? = nil,
        chapterName: String? = nil,
        volume: Float? = nil,
        chapter: Float? = nil
    ) async throws(LocalFileManagerError) {
        throw LocalFileManagerError.invalidFileType
    }

    // Legacy entry points fail closed. Only the offline library updates the index.
    func setCover(for mangaKey: String, image: PlatformImage) async -> String? { nil }
    func removeManga(with mangaId: String) async {}
    func removeChapter(mangaId: String, chapterId: String) async {}
    func removeAllLocalFiles() async {}
    func scanLocalFiles() async {}
}
