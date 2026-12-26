import SwiftUI
import AidokuRunner

@MainActor
final class OfflineShelf: ObservableObject {
    static let shared = OfflineShelf()
    static let stateURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LocalShelf-v1.json")
    @Published var state = ShelfState() {
        didSet {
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

    func start() async {
        guard !started else { return }
        started = true
        do {
            if FileManager.default.fileExists(atPath: Self.stateURL.path) {
                state = try JSONDecoder().decode(ShelfState.self, from: Data(contentsOf: Self.stateURL))
            }
            await reload(scan: state.catalog == nil)
        } catch { problem = error.localizedDescription }
    }

    func reload(scan: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            var ids = state.catalog
            if scan { ids = try await db.indexOffline() }
            let found = try await db.offlineBooks().filter { ids?.contains($0.id) == true }
            var next = state
            if next.catalog == nil { next.assign(found.filter(\.wasFavorite).map(\.id), to: "") }
            next.catalog = ids
            state = next
            books = found
            revision += 1
            await refreshHistory()
        } catch { problem = error.localizedDescription }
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
                      let file = LocalCover.file(for: address, documents: FileManager.default.documentDirectory) else { return }
                let thumb = await Task.detached(priority: .utility) { LocalCover.thumbnail(file, pixels: 520) }.value
                guard !Task.isCancelled, let thumb else { return }
                let result = UIImage(cgImage: thumb)
                Self.cache.totalCostLimit = 60 * 1024 * 1024
                Self.cache.setObject(result, forKey: key, cost: thumb.bytesPerRow * thumb.height)
                image = result
            }
    }
}
