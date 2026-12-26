import SwiftUI
import AidokuRunner

@MainActor
final class OfflineShelf: ObservableObject {
    static let shared = OfflineShelf()
    static let stateURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LocalShelf-v1.json")
    @Published var state = ShelfState() {
        didSet {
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
    @Published private(set) var customRoot = false
    private var scoped: URL?
    private var needsSelection = false
    private var pendingRefresh = false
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
                problem = "已保留无法读取的旧分组记录，将重新扫描漫画。"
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
                await selectDirectory(url)
            } catch {
                needsSelection = true
                report = "请重新选择保存漫画的 Local 文件夹。"
            }
        } else {
            await useDefault()
        }
    }

    func useDefault() async {
        guard !busy else { return }
        do {
            let url = try OfflinePaths.defaultRoot(in: FileManager.default.documentDirectory)
            scoped?.stopAccessingSecurityScopedResource()
            scoped = nil
            if root != url { books = [] }
            root = url
            OfflinePaths.currentRoot = url
            needsSelection = false
            customRoot = false
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            await reload()
        } catch {
            report = "无法打开默认目录，" + error.localizedDescription
            problem = report
        }
    }

    func selectDirectory(_ url: URL) async {
        guard !busy else { return }
        let granted = url.startAccessingSecurityScopedResource()
        do {
            let directory = try url.resourceValues(forKeys: [.isDirectoryKey])
            guard directory.isDirectory == true else { throw CocoaError(.fileReadUnknown) }
            let data = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
            scoped?.stopAccessingSecurityScopedResource()
            scoped = granted ? url : nil
            if root != url { books = [] }
            root = url
            OfflinePaths.currentRoot = url
            customRoot = true
            needsSelection = false
            UserDefaults.standard.set(data, forKey: bookmarkKey)
            await reload()
            if data == nil { problem = "已读取当前目录，但无法保存授权，下次启动请重新选择。" }
        } catch {
            if granted { url.stopAccessingSecurityScopedResource() }
            problem = "无法访问所选文件夹，请重新选择 Local。" + error.localizedDescription
        }
    }

    func reload() async {
        guard started, !needsSelection else { return }
        guard !busy else { pendingRefresh = true; return }
        busy = true
        defer { busy = false }
        repeat {
            pendingRefresh = false
            do {
                let summary = try await db.indexOffline(root: root)
                let all = try await db.offlineBooks()
                var seen = Set<String>()
                let found = all.filter { summary.ids.contains($0.id) && seen.insert($0.id).inserted }
                var next = state
                if next.catalog == nil || (next.catalog?.isEmpty == true && next.membership.isEmpty) {
                    next.assign(found.filter(\.wasFavorite).map(\.id), to: "")
                }
                next.catalog = summary.ids
                state = next
                books = found
                revision += 1
                report = "发现 \(summary.folders) 个文件夹，识别 \(found.count) 本漫画"
                if summary.skipped > 0 {
                    report += "，跳过 \(summary.skipped) 个。\n" + (summary.firstIssue ?? "")
                }
                if summary.ids.count != found.count { report += "\n书目索引不完整，请重新扫描。" }
                await refreshHistory()
            } catch {
                report = "读取目录失败，" + error.localizedDescription
                problem = report
            }
        } while pendingRefresh
    }

    func refreshHistory() async {
        do { records = try await db.offlineHistory() }
        catch { problem = error.localizedDescription }
    }

    func last(_ key: String) -> Date {
        records[key]?.values.map(\.date).max() ?? .distantPast
    }

    func toggle(_ key: String) {
        if state.marks.contains(key) { state.marks.remove(key) }
        else { state.marks.insert(key) }
    }

    var sections: [ShelfGroup] { state.groups + [ShelfGroup(id: "", name: "未分组")] }
}

struct ShelfCover: View {
    let book: OfflineBook
    @EnvironmentObject var shelf: OfflineShelf
    @State private var image: UIImage?
    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        Color.secondary.opacity(0.12).aspectRatio(0.7, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .task(id: "\(shelf.revision)/\(book.id)") {
                let key = "\(shelf.revision)/\(book.id)" as NSString
                image = Self.cache.object(forKey: key)
                guard image == nil, let address = book.manga.cover.flatMap({ URL(string: $0) }),
                      let file = OfflinePaths.cover(address, root: shelf.root) else { return }
                let thumb = await Task.detached(priority: .utility) { LocalCover.thumbnail(file, pixels: 520) }.value
                guard !Task.isCancelled, let thumb else { return }
                let result = UIImage(cgImage: thumb)
                Self.cache.totalCostLimit = 60 * 1024 * 1024
                Self.cache.setObject(result, forKey: key, cost: thumb.bytesPerRow * thumb.height)
                image = result
            }
    }
}
