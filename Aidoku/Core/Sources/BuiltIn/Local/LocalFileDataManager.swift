//
//  LocalFileDataManager.swift
//  Aidoku
//
//  Created by Skitty on 6/10/25.
//

import AidokuRunner
import CoreData
import ZIPFoundation

final actor LocalFileDataManager {
    static let shared = LocalFileDataManager()

    private let context: NSManagedObjectContext
    private let objectExecutor: ObjectActorSerialExecutor
    public nonisolated let unownedExecutor: UnownedSerialExecutor

    init() {
        context = CoreDataManager.shared.container.newBackgroundContext()
        context.automaticallyMergesChangesFromParent = true
        context.mergePolicy = NSMergePolicy(merge: .mergeByPropertyObjectTrumpMergePolicyType)
        self.objectExecutor = ObjectActorSerialExecutor(context: context)
        self.unownedExecutor = objectExecutor.asUnownedSerialExecutor()
    }
}

// MARK: Checking
extension LocalFileDataManager {
    // check if a series exists in the db with the given name (id)
    func hasSeries(id: String) -> Bool {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", id, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        return (try? context.count(for: request)) == 1
    }

    // check if a series has a chapter with the given volume and chapter numbers
    func hasChapter(series: String, volume: Float?, chapter: Float?) -> Bool {
        let request = ChapterObject.fetchRequest()
        var predicateString = "sourceId == %@ AND mangaId == %@"
        var args: [Any] = [LocalSourceRunner.sourceKey, series]
        if let volume {
            predicateString += " AND volume == %@"
            args.append(NSNumber(value: volume))
        } else {
            predicateString += " AND (volume = nil OR volume == -1)"
        }
        if let chapter {
            predicateString += " AND chapter == %@"
            args.append(NSNumber(value: chapter))
        } else {
            predicateString += " AND (chapter = nil OR chapter == -1)"
        }
        request.predicate = NSPredicate(format: predicateString, argumentArray: args)
        request.fetchLimit = 1
        return (try? context.count(for: request)) == 1
    }

    // get the next chapter number to assign a new chapter for a series
    func getNextChapterNumber(series: String) -> Float {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@ AND mangaId == %@", LocalSourceRunner.sourceKey, series)
        guard let results = try? context.fetch(request) else { return 1}

        // get all chapter numbers
        let chapterNums = Set(results.compactMap { $0.chapter?.floatValue })

        // find lowest chapter number that doesn't exist
        var nextChapterGuess = 1
        while true {
            if chapterNums.contains(Float(nextChapterGuess)) {
                nextChapterGuess += 1
            } else {
                return Float(nextChapterGuess)
            }
        }
    }
}

// MARK: Fetching
extension LocalFileDataManager {
    // fetch list of series with some basic info from db
    func fetchLocalSeriesInfo(query: String? = nil) -> [LocalSeriesInfo] {
        let request = MangaObject.fetchRequest()
        request.predicate = if let query, !query.isEmpty {
            NSPredicate(format: "sourceId == %@ AND title CONTAINS[cd] %@", LocalSourceRunner.sourceKey, query)
        } else {
            NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
        }
        request.sortDescriptors = [NSSortDescriptor(key: "fileInfo.dateCreated", ascending: false)]
        do {
            let results = try context.fetch(request)
            return results.map {
                LocalSeriesInfo(
                    coverUrl: $0.cover ?? "",
                    name: $0.title,
                    chapterCount: $0.chapters?.count ?? 0
                )
            }
        } catch {
            LogManager.logger.error("Failed to fetch local manga: \(error)")
            return []
        }
    }

    // fetch all series from db that have associated local file information
    func fetchLocalSeries(query: String? = nil) -> [AidokuRunner.Manga] {
        let request = MangaObject.fetchRequest()
        request.predicate = if let query, !query.isEmpty {
            NSPredicate(format: "sourceId == %@ AND title CONTAINS[cd] %@", LocalSourceRunner.sourceKey, query)
        } else {
            NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
        }
        request.sortDescriptors = [NSSortDescriptor(key: "fileInfo.dateCreated", ascending: false)]
        do {
            let results = try context.fetch(request)
            return results.map { $0.toNewManga() }
        } catch {
            LogManager.logger.error("Failed to fetch local manga: \(error)")
            return []
        }
    }

    // fetch a series from db with specified id
    func fetchLocalSeries(id: String) -> AidokuRunner.Manga? {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", id, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        do {
            let results = try context.fetch(request)
            return results.first?.toNewManga()
        } catch {
            LogManager.logger.error("Failed to fetch local manga: \(error)")
            return nil
        }
    }

    // fetch local chapters for a series from db
    func fetchChapters(mangaId: String) -> [AidokuRunner.Chapter] {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(format: "mangaId == %@ AND sourceId == %@", mangaId, LocalSourceRunner.sourceKey)
        request.sortDescriptors = [NSSortDescriptor(key: "sourceOrder", ascending: true)]
        do {
            let results = try context.fetch(request)
            return results.map { $0.toNewChapter() }
        } catch {
            LogManager.logger.error("Failed to fetch local manga chapters: \(error)")
            return []
        }
    }

    // get the path to the zip archive for a chapter
    func fetchChapterArchivePath(mangaId: String, chapterId: String) -> String? {
        let chapterRequest = ChapterObject.fetchRequest()
        chapterRequest.predicate = NSPredicate(
            format: "mangaId == %@ AND id == %@ AND sourceId == %@",
            mangaId,
            chapterId,
            LocalSourceRunner.sourceKey
        )
        chapterRequest.fetchLimit = 1
        guard
            let chapter = (try? self.context.fetch(chapterRequest))?.first,
            let fileInfo = chapter.fileInfo,
            let cbzPath = fileInfo.path
        else {
            return nil
        }
        return cbzPath
    }
}

// MARK: Removing
extension LocalFileDataManager {
    // remove a manga object (and all associated chapters) from the db
    func removeManga(with mangaId: String) -> String? {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "id == %@ AND sourceId == %@",
            mangaId,
            LocalSourceRunner.sourceKey
        )
        // fetch all mangaobjects with this id, due to possible duplication bug
        guard let mangaObjects = try? self.context.fetch(request) else {
            return nil // nothing to remove
        }

        var mangaPath: String?

        for mangaObject in mangaObjects {
            guard mangaObject.libraryObject == nil else {
                // if the manga is in the library, we can't remove it from db (?)
                // todo: we should probably still remove it, just have a warning
                continue
            }

            // remove associated chapter objects
            if let chapters = mangaObject.chapters as? Set<ChapterObject> {
                for chapter in chapters {
                    // remove associated fileInfo
                    if let fileInfo = chapter.fileInfo {
                        context.delete(fileInfo)
                    }
                    context.delete(chapter)
                }
            }

            mangaPath = mangaObject.fileInfo?.path

            // remove file info
            if let fileInfo = mangaObject.fileInfo {
                context.delete(fileInfo)
            }

            // remove manga object
            context.delete(mangaObject)

            try? context.save()
        }

        return mangaPath
    }

    // remove a chapter object from the db
    func removeChapter(mangaId: String, chapterId: String) -> String? {
        let request = ChapterObject.fetchRequest()
        request.predicate = NSPredicate(
            format: "id == %@ AND mangaId == %@ AND sourceId == %@",
            chapterId,
            mangaId,
            LocalSourceRunner.sourceKey
        )
        request.fetchLimit = 1
        guard let object = (try? self.context.fetch(request))?.first else {
            return nil // nothing to remove
        }

        let filePath = object.fileInfo?.path

        // remove file info
        if let fileInfo = object.fileInfo {
            context.delete(fileInfo)
        }

        // remove chapter object
        context.delete(object)

        try? context.save()

        // only report the file for removal if no other chapters still reference it
        if let filePath {
            let request = ChapterObject.fetchRequest()
            request.predicate = NSPredicate(
                format: "mangaId == %@ AND sourceId == %@ AND fileInfo.path == %@",
                mangaId,
                LocalSourceRunner.sourceKey,
                filePath
            )
            request.fetchLimit = 1
            if let remaining = try? context.count(for: request), remaining > 0 {
                return nil
            }
        }

        return filePath
    }

    // removes unavailable chapters for a manga and returns a list of file names of chapters remaining in the db
    func removeMissingChapters(
        mangaId: String,
        availableChapters: Set<String>
    ) -> Set<String> {
        // fetch db chapters for the manga
        let dbChapters: [ChapterObject] = {
            let request = ChapterObject.fetchRequest()
            request.predicate = NSPredicate(
                format: "mangaId == %@ AND sourceId == %@",
                mangaId,
                LocalSourceRunner.sourceKey
            )
            return (try? self.context.fetch(request)) ?? []
        }()

        // remove chapters from db that no longer exist on disk
        let chaptersToRemove = dbChapters.filter { chapter in
            guard let path = chapter.fileInfo?.path else { return false }
            let fileName = URL(fileURLWithPath: path).lastPathComponent
            return !availableChapters.contains(fileName)
        }
        for chapter in chaptersToRemove {
            self.context.delete(chapter)
        }

        try? self.context.save()

        // get db chapters file names
        let dbChapterFileNames: Set<String> = Set(dbChapters.compactMap { chapter in
            guard !chaptersToRemove.contains(chapter) else { return nil }
            guard let path = chapter.fileInfo?.path else { return nil }
            return URL(fileURLWithPath: path).lastPathComponent
        })

        return dbChapterFileNames
    }
}

// MARK: Creating
extension LocalFileDataManager {
    func createManga(
        url: URL,
        id: String,
        title: String,
        cover: String? = nil,
        description: String? = nil,
        viewer: AidokuRunner.Viewer = .unknown,
        comicInfo: ComicInfo? = nil
    ) {
        let fileInfo = LocalFileInfoObject(context: context)
        fileInfo.path = removeDocumentsDirPrefix(from: url)
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        fileInfo.dateCreated = values?.creationDate
        fileInfo.dateModified = values?.contentModificationDate

        let object = MangaObject(context: context)

        if let comicInfo {
            let basicManga = AidokuRunner.Manga(
                sourceKey: LocalSourceRunner.sourceKey,
                key: id,
                title: title,
                cover: cover,
                description: description,
                viewer: viewer
            )
            var detailedManga = comicInfo.copy(into: basicManga)
            detailedManga.title = title
            detailedManga.description = description ?? detailedManga.description
            object.load(from: detailedManga)
        } else {
            object.id = id
            object.sourceId = LocalSourceRunner.sourceKey
            object.title = title
            object.cover = cover
            object.desc = description
            object.viewer = switch viewer {
                case .unknown: 0
                case .rightToLeft: 1
                case .leftToRight: 2
                case .vertical: 3
                case .webtoon: 4
            }
        }
        object.fileInfo = fileInfo

        try? context.save()
    }

    func createChapter(
        mangaId: String,
        url: URL,
        id: String,
        title: String? = nil,
        volume: Float? = nil,
        chapter: Float? = nil,
        comicInfo: ComicInfo? = nil
    ) {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@ AND sourceId == %@", mangaId, LocalSourceRunner.sourceKey)
        request.fetchLimit = 1
        guard let mangaObject = (try? context.fetch(request))?.first else { return }

        // create chapter in db
        let fileInfo = LocalFileInfoObject(context: self.context)
        fileInfo.path = removeDocumentsDirPrefix(from: url)
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
        fileInfo.dateCreated = values?.creationDate
        fileInfo.dateModified = values?.contentModificationDate

        let chapterObject = ChapterObject(context: self.context)

        if let comicInfo {
            let basicChapter = AidokuRunner.Chapter(
                key: id,
                title: title,
                chapterNumber: chapter,
                volumeNumber: volume,
                dateUploaded: values?.contentModificationDate
            )
            var detailedChapter = comicInfo.copy(into: basicChapter)
            detailedChapter.title = title ?? detailedChapter.title
            chapterObject.load(
                from: detailedChapter,
                mangaId: .init(sourceKey: LocalSourceRunner.sourceKey, mangaKey: mangaId)
            )
        } else {
            chapterObject.id = id
            chapterObject.mangaId = mangaId
            chapterObject.sourceId = LocalSourceRunner.sourceKey
            chapterObject.title = title
            chapterObject.volume = volume.map { NSNumber(value: $0) }
            chapterObject.chapter = chapter.map { NSNumber(value: $0) }
            chapterObject.dateUploaded = values?.contentModificationDate
        }
        chapterObject.manga = mangaObject
        chapterObject.fileInfo = fileInfo
        // add to the top of the chapter list
        chapterObject.sourceOrder = -Int16((mangaObject.chapters?.count ?? 0) + 1)

        mangaObject.addToChapters(chapterObject)

        try? context.save()
    }
}

// MARK: Miscellaneous
extension LocalFileDataManager {
    // finds manga in db but not on disk and manga on disk but not in db, and fix broken manga covers
    func findMangaDiskChanges(mangaFolders: [URL]) -> (toRemove: Set<String>, toAdd: Set<String>) {
        let folderMangaIds = Set(mangaFolders.map { $0.lastPathComponent.normalized })

        // fetch all local manga objects from db
        let coreDataManga: [MangaObject] = {
            let request = MangaObject.fetchRequest()
            request.predicate = NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
            return (try? self.context.fetch(request)) ?? []
        }()
        let dbMangaIds = Set(coreDataManga.map { $0.id })
        let toRemove = dbMangaIds.subtracting(folderMangaIds)

        // Reconcile existing records even when no chapters were added.
        let folders = Dictionary(mangaFolders.map { ($0.lastPathComponent.normalized, $0) },
                                 uniquingKeysWith: { first, _ in first })
        var repaired = 0
        var missing = 0
        for manga in coreDataManga {
            guard let folder = folders[manga.id] else { continue }
            guard let cover = LocalCover.find(in: folder, current: manga.cover) else {
                missing += 1
                continue
            }
            if manga.cover != cover {
                manga.cover = cover
                repaired += 1
            }
        }
        if repaired > 0 {
            do {
                try context.save()
            } catch {
                LogManager.logger.error("LocalCover: database save failed (code \((error as NSError).code))")
            }
        }
        LogManager.logger.info("LocalCover: existing=\(coreDataManga.count) changed=\(repaired) missing=\(missing)")
        return (
            // manga that no longer exist on disk
            toRemove,
            // manga that exist on disk but not in db
            folderMangaIds.subtracting(dbMangaIds)
        )
    }
}

// MARK: Helpers
extension LocalFileDataManager {
    private func removeDocumentsDirPrefix(from url: URL) -> String {
        let documentsDirPath = FileManager.default.documentDirectory.path + "/"
        let path = url.path.replacingOccurrences(of: documentsDirPath, with: "")
        let privatePrefix = "/private"
        if path.hasPrefix(privatePrefix) {
            return String(path.dropFirst(privatePrefix.count))
        }
        return path
    }
}

struct OfflineBook: Identifiable {
    let manga: AidokuRunner.Manga
    let count: Int
    let wasFavorite: Bool
    let search: ShelfSearchEntry
    var id: String { manga.key }
}

struct OfflineProgress {
    let date: Date
    let page: Int
    let total: Int
    let done: Bool
}

extension LocalFileDataManager {
    func offlineBooks() throws -> [OfflineBook] {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@", "local")
        request.sortDescriptors = [NSSortDescriptor(key: "fileInfo.dateCreated", ascending: false)]
        request.relationshipKeyPathsForPrefetching = ["fileInfo"]
        return try context.fetch(request).map { row in
            let count = (row.value(forKey: "chapterCount") as? NSNumber)?.intValue ?? row.chapters?.count ?? 0
            let search = ShelfSearchEntry(
                key: row.id, title: row.title, author: row.author ?? "", artist: row.artist ?? "",
                tags: row.tags ?? [], summary: row.desc ?? "", total: count, date: row.fileInfo?.dateCreated ?? .distantPast
            )
            return OfflineBook(manga: row.toNewManga(), count: count, wasFavorite: row.libraryObject != nil, search: search)
        }
    }

    func offlineHistory() throws -> [String: [String: OfflineProgress]] {
        let request = HistoryObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@", "local")
        var result = [String: [String: OfflineProgress]]()
        for row in try context.fetch(request) where row.chapter != nil {
            result[row.mangaId, default: [:]][row.chapterId] = OfflineProgress(
                date: row.dateRead ?? .distantPast, page: Int(row.progress), total: Int(row.total), done: row.completed
            )
        }
        return result
    }

    struct ScanResult: Sendable {
        var ids = Set<String>()
        var stamps = [String: String]()
        var folders = 0
        var skipped = 0
        var partial = 0
        var issues = [String]()
        var unavailable = Set<String>()
    }

    func indexOffline(root: URL) throws -> ScanResult {
        var report = ScanResult()
        let entries = try LocalImageFolder.entries(in: root) { url, error in
            report.unavailable.insert(url.lastPathComponent.normalized)
            report.issues.append(url.lastPathComponent + "：" + LocalImageFolder.describe(error))
        }
        let folders = entries.filter { $0.hasDirectoryPath }
        report.folders = folders.count
        let rootIncomplete = !report.unavailable.isEmpty
        for folder in folders {
            let key = folder.lastPathComponent.normalized
            let label = "「" + key + "」"
            do {
                var warnings = [String]()
                let items = try LocalImageFolder.entries(in: folder) { url, error in
                    warnings.append(url.lastPathComponent + "：" + LocalImageFolder.describe(error))
                }
                let scan = LocalImageFolder.scan(items, archives: LocalFileManager.allowedFileExtensions,
                                                 archiveOK: LocalFileManager.hasReadablePages(inArchiveAt:))
                warnings.append(contentsOf: scan.issues)
                report.issues.append(contentsOf: warnings.map { label + " / " + $0 })
                guard !scan.files.isEmpty else {
                    report.skipped += 1
                    report.unavailable.insert(key)
                    if warnings.isEmpty { report.issues.append(label + "：未找到章节目录或 ZIP / CBZ") }
                    continue
                }
                let stamp = try indexBook(folder, key: key, files: scan.files, entries: items,
                                          complete: warnings.isEmpty)
                if context.hasChanges { try context.save() }
                if let stamp { report.stamps[key] = stamp }
                if !warnings.isEmpty { report.partial += 1 }
                report.ids.insert(key)
            } catch {
                context.rollback()
                report.unavailable.insert(key)
                report.skipped += 1
                report.issues.append(label + "：" + LocalImageFolder.describe(error))
            }
        }
        // Only prune books confirmed absent from a successfully listed, nonempty root.
        if !rootIncomplete && !folders.isEmpty {
            do {
                try pruneLocal(keeping: report.ids, failedKeys: report.unavailable)
                if context.hasChanges { try context.save() }
            } catch {
                context.rollback()
                report.issues.append("清理旧记录失败：" + LocalImageFolder.describe(error))
            }
        }
        return report
    }

    private func pruneLocal(keeping keys: Set<String>, failedKeys: Set<String>) throws {
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@", LocalSourceRunner.sourceKey)
        let removed = try context.fetch(request).filter { !keys.contains($0.id) && !failedKeys.contains($0.id) }
        guard !removed.isEmpty else { return }

        for book in removed {
            let historyRequest = HistoryObject.fetchRequest()
            historyRequest.predicate = NSPredicate(
                format: "sourceId == %@ AND mangaId == %@",
                LocalSourceRunner.sourceKey,
                book.id
            )
            for history in try context.fetch(historyRequest) {
                context.delete(history)
            }
            let chapterRequest = ChapterObject.fetchRequest()
            chapterRequest.predicate = NSPredicate(
                format: "sourceId == %@ AND mangaId == %@",
                LocalSourceRunner.sourceKey,
                book.id
            )
            for chapter in try context.fetch(chapterRequest) {
                if let fileInfo = chapter.fileInfo { context.delete(fileInfo) }
                context.delete(chapter)
            }
            if let library = book.libraryObject { context.delete(library) }
            if let fileInfo = book.fileInfo { context.delete(fileInfo) }
            context.delete(book)
        }
        LogManager.logger.info("Removed \(removed.count) local manga record(s) no longer present on disk")
    }

    private func indexBook(_ folder: URL, key: String, files: [URL], entries: [URL], complete: Bool) throws -> String? {
        let xml = entries.first { !$0.hasDirectoryPath && $0.lastPathComponent.lowercased() == "comicinfo.xml" }
        let info = xml.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .flatMap { ComicInfo.load(xmlString: $0) }
        let base = AidokuRunner.Manga(sourceKey: "local", key: key, title: info?.title ?? key, cover: LocalCover.find(files: entries))
        let request = MangaObject.fetchRequest()
        request.predicate = NSPredicate(format: "sourceId == %@ AND id == %@", "local", key)
        let book = try context.fetch(request).first ?? MangaObject(context: context)
        book.load(from: info?.copy(into: base) ?? base, override: true)
        let status: AidokuRunner.PublishingStatus
        switch info?.localStatus?.lowercased() {
        case "ongoing": status = .ongoing
        case "completed", "publishing finished": status = .completed
        case "cancelled": status = .cancelled
        case "on hiatus": status = .hiatus
        default: status = .unknown
        }
        book.status = Int16(status.rawValue)
        if book.title.isEmpty { book.title = key }
        if book.fileInfo == nil {
            let record = LocalFileInfoObject(context: context)
            record.dateCreated = Date()
            book.fileInfo = record
        }
        book.fileInfo?.path = "Local/" + folder.lastPathComponent
        let chapters = ChapterObject.fetchRequest()
        chapters.predicate = NSPredicate(format: "sourceId == %@ AND mangaId == %@", "local", key)
        var old = [String: ChapterObject]()
        for row in try context.fetch(chapters) {
            if let path = row.fileInfo?.path { old[URL(fileURLWithPath: path).lastPathComponent] = row }
        }
        for (offset, file) in files.enumerated() {
            let name = file.lastPathComponent
            let row = old.removeValue(forKey: name) ?? ChapterObject(context: context)
            if row.isInserted {
                row.id = UUID().uuidString
                row.sourceId = "local"
                row.mangaId = key
                row.manga = book
                row.fileInfo = LocalFileInfoObject(context: context)
            }
            row.sourceId = "local"
            row.mangaId = key
            row.manga = book
            row.fileInfo?.path = "Local/" + folder.lastPathComponent + "/" + name
            row.title = file.hasDirectoryPath ? name : file.deletingPathExtension().lastPathComponent
            row.sourceOrder = Int16(clamping: -offset)
            row.chapter = NSNumber(value: LocalFileNameParser.getMangaChapterNumber(from: name) ?? Float(offset + 1))
        }
        for obsolete in old.values where complete {
            if let file = obsolete.fileInfo { context.delete(file) }
            context.delete(obsolete)
        }
        guard let cover = base.cover, let address = URL(string: cover),
              let file = OfflinePaths.cover(address, root: folder.deletingLastPathComponent()),
              let metadata = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = metadata.contentModificationDate else { return nil }
        return String(modified.timeIntervalSinceReferenceDate) + "-" + String(metadata.fileSize ?? 0)
    }
}
