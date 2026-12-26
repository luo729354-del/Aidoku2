import SwiftUI
import AidokuRunner

@MainActor
final class OfflineShelf: ObservableObject {
    static let shared = OfflineShelf()
    static let stateURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LocalShelf-v1.json")
    @Published var state = ShelfState() {
        didSet {
            if oldValue.order != state.order || oldValue.membership != state.membership || oldValue.sort != state.sort {
                revision &+= 1
            }
            guard !restoring else { return }
            do {
                let url = Self.stateURL
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(state).write(to: url, options: .atomic)
            } catch { problem = error.localizedDescription }
        }
    }
    @Published var books = [OfflineBook]()
    @Published var records = [String: [String: OfflineProgress]]()
    @Published var problem: String?
    @Published var busy = false
    @Published var detail: OfflineBook?
    @Published var revision = 0
    private var started = false
    private let db = LocalFileDataManager.shared

    @Published private(set) var root = FileManager.default.documentDirectory.appendingPathComponent("Local", isDirectory: true)
    @Published private(set) var report = ""
    @Published private(set) var scanIssues = [String]()
    @Published private(set) var customRoot = false
    private var scoped: URL?
    private var needsSelection = false
    private(set) var readCounts = [String: Int]()
    private var readDates = [String: Date]()
    private(set) var recent = [OfflineBook]()
    private let worker = GridWorker()
    private var storageID: String { customRoot ? (state.storageID ?? "selected") : "default" }
    private(set) var coverFiles = [String: CoverFile]()
    private var restoring = false
    private let bookmarkKey = "Offline.selectedLocalFolder.v1"

    var directoryName: String {
        if needsSelection { return "原目录授权失效，请重新选择 Local" }
        if customRoot { return "已选目录 · " + root.pathComponents.suffix(2).joined(separator: " / ") }
        return "我的 iPad / Aidoku2 / " + root.lastPathComponent
    }

    func start() async {
        guard !started else { return }
        started = true
        do {
            if FileManager.default.fileExists(atPath: Self.stateURL.path) {
                restoring = true
                defer { restoring = false }
                state = try JSONDecoder().decode(ShelfState.self, from: Data(contentsOf: Self.stateURL))
            }
        } catch {
            let backup = Self.stateURL.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".json")
            do {
                try FileManager.default.copyItem(at: Self.stateURL, to: backup)
                problem = "已保留无法读取的旧分组记录，请下拉刷新本地书目。"
            } catch {
                restoring = true
                problem = "无法读取或备份分组记录，本次仅浏览漫画。"
            }
        }
        if let data = UserDefaults.standard.data(forKey: bookmarkKey) {
            do {
                var stale = false
                let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
                needsSelection = true
                if stale,
                   let fresh = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
                    // Replace a stale bookmark with a fresh one; selectDirectory also rewrites it on success.
                    UserDefaults.standard.set(fresh, forKey: bookmarkKey)
                }
                await selectDirectory(url, restoringBookmark: true)
            } catch {
                needsSelection = true
                problem = "目录授权已失效，请在设置中重新选择 Local。"
            }
        } else {
            await useDefault(restoringBookmark: true)
        }
    }

    func useDefault(restoringBookmark: Bool = false) async {
        guard !busy else { return }
        do {
            let url = try OfflinePaths.defaultRoot(in: FileManager.default.documentDirectory)
            scoped?.stopAccessingSecurityScopedResource()
            scoped = nil
            let changed = root.standardizedFileURL != url.standardizedFileURL || needsSelection || customRoot
            root = url
            OfflinePaths.currentRoot = url
            needsSelection = false
            customRoot = false
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            if restoringBookmark { await restoreIndex() }
            else if changed { switchDirectory() }
        } catch {
            report = "无法打开默认目录，" + error.localizedDescription
            problem = report
        }
    }

    func selectDirectory(_ url: URL, restoringBookmark: Bool = false) async {
        guard !busy else { return }
        let granted = url.startAccessingSecurityScopedResource()
        do {
            let directory = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard directory.isDirectory == true else { throw CocoaError(.fileReadUnknown) }
            let data = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            scoped?.stopAccessingSecurityScopedResource()
            scoped = granted ? url : nil
            let changed = root.standardizedFileURL != url.standardizedFileURL || needsSelection
            root = url
            OfflinePaths.currentRoot = url
            customRoot = true
            needsSelection = false
            if let data { UserDefaults.standard.set(data, forKey: bookmarkKey) }
            else if !restoringBookmark { UserDefaults.standard.removeObject(forKey: bookmarkKey) }
            if restoringBookmark { await restoreIndex() }
            else if changed { switchDirectory() }
            if data == nil { problem = "已读取当前目录，但无法保存授权，下次启动请重新选择。" }
        } catch {
            if granted { url.stopAccessingSecurityScopedResource() }
            problem = "无法访问所选文件夹，请重新选择 Local。" + error.localizedDescription
        }
    }

    private func switchDirectory() {
        var next = state
        next.catalog = []
        next.storageID = customRoot ? UUID().uuidString : nil
        next.coverStamps = nil
        state = next
        books = []
        coverFiles = [:]
        recent = []
        report = ""
        scanIssues = []
        revision &+= 1
        CoverPool.shared.reset()
    }

    private func restoreIndex() async {
        guard let ids = state.catalog, !ids.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            let all = try await db.offlineBooks()
            install(all, ids: ids)
            await refreshHistory()
        } catch { problem = error.localizedDescription }
    }

    private func install(_ all: [OfflineBook], ids: Set<String>) {
        var seen = Set<String>()
        let found = all.filter { ids.contains($0.id) && seen.insert($0.id).inserted }
        let directory = root
        let scope = storageID
        let stamps = state.coverStamps ?? [:]
        var files = [String: CoverFile]()
        for book in found {
            guard let name = book.manga.cover, let address = URL(string: name),
                  let file = OfflinePaths.cover(address, root: directory) else { continue }
            files[book.id] = CoverFile(url: file, key: scope + "/" + name + "/" + (stamps[book.id] ?? "legacy"))
        }
        coverFiles = files
        books = found
        revision &+= 1
    }

    // The only caller is the Local tab's pull-to-refresh action.
    func refreshFromDisk() async {
        guard started, !busy else { return }
        guard !needsSelection else { problem = "请在设置中重新选择 Local 目录。"; return }
        busy = true
        defer { busy = false }
        do {
            let summary = try await db.indexOffline(root: root)
            let all = try await db.offlineBooks()
            var next = state
            if next.catalog == nil || (next.catalog?.isEmpty == true && next.membership.isEmpty) {
                next.assign(all.filter { $0.wasFavorite && summary.ids.contains($0.id) }.map(\.id), to: "")
            }
            let previous = state.catalog ?? Set<String>()
            let retained = summary.folders == 0 ? previous : previous.intersection(summary.unavailable)
            let visible = summary.ids.union(retained)
            next.catalog = visible
            var stamps = summary.stamps
            for id in retained { stamps[id] = state.coverStamps?[id] }
            next.coverStamps = stamps
            state = next
            install(all, ids: visible)
            await refreshHistory()
            CoverPool.shared.prepare(books.compactMap { coverFiles[$0.id] })
            let reused = books.filter { retained.contains($0.id) }.count
            report = "目录 \(summary.folders) · 识别 \(summary.ids.count) 本（含部分异常 \(summary.partial) 本）· 未识别 \(summary.skipped) 本"
            if reused > 0 { report += " · 沿用旧记录 \(reused) 本" }
            scanIssues = summary.issues
            if summary.folders == 0 { scanIssues.append("没有找到漫画目录，请确认所选位置。已保留上次书目。") }
        } catch {
            report = "本次刷新失败"
            scanIssues = [LocalImageFolder.describe(error)]
            problem = "读取目录失败，" + error.localizedDescription
        }
    }

    func refreshHistory() async {
        do {
            let fresh = try await db.offlineHistory()
            readCounts = fresh.mapValues { $0.values.filter { $0.done }.count }
            readDates = fresh.mapValues { $0.values.map(\.date).max() ?? .distantPast }
            recent = books.filter { fresh[$0.id] != nil }.sorted { last($0.id) > last($1.id) }
            records = fresh
            revision &+= 1
        } catch { problem = error.localizedDescription }
    }

    func last(_ key: String) -> Date { readDates[key] ?? .distantPast }

    func grid(_ request: GridRequest) async throws -> GridSnapshot {
        try await worker.make(request, books: books, state: state, read: readCounts, dates: readDates)
    }

    func toggle(_ key: String) {
        if state.marks.contains(key) { state.marks.remove(key) }
        else { state.marks.insert(key) }
    }

    var sections: [ShelfGroup] { state.groups + [ShelfGroup(id: "", name: "未分组")] }
}

