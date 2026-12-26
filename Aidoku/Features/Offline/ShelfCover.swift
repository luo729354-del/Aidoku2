import SwiftUI
import CryptoKit
import ImageIO
import UIKit

struct CoverFile: Sendable {
    let url: URL
    let key: String

    private static let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("OfflineThumbnails-v1", isDirectory: true)

    private var destination: URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return Self.directory.appendingPathComponent(name + ".jpg", isDirectory: false)
    }

    // Never store generated images next to the user's comics.
    func read(prepareOnly: Bool = false) -> UIImage? {
        let cached = destination
        if FileManager.default.fileExists(atPath: cached.path) {
            if prepareOnly { return nil }
            if let image = LocalCover.thumbnail(cached, pixels: 448) { return UIImage(cgImage: image) }
        }
        guard let thumb = LocalCover.thumbnail(url, pixels: 448) else { return nil }
        let image = UIImage(cgImage: thumb)
        if let bytes = image.jpegData(compressionQuality: 0.87) {
            try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
            try? bytes.write(to: cached, options: .atomic)
        }
        return image
    }

    static func trim() {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys)) else { return }
        var total = 0
        var items: [(URL, Date, Int)] = []
        for file in files where file.pathExtension == "jpg" {
            guard let values = try? file.resourceValues(forKeys: keys), let size = values.fileSize else { continue }
            total += size
            items.append((file, values.contentModificationDate ?? .distantPast, size))
        }
        let limit = 384 * 1024 * 1024
        if total <= limit { return }
        for item in items.sorted(by: { $0.1 < $1.1 }) {
            if total <= limit { break }
            try? fm.removeItem(at: item.0)
            total -= item.2
        }
    }
}

@MainActor
final class CoverPool {
    static let shared = CoverPool()
    private let memory = NSCache<NSString, UIImage>()
    private let queue = OperationQueue()
    private let warming = OperationQueue()
    private typealias Handler = (UIImage?) -> Void
    private final class Job {
        let work = BlockOperation()
        var clients = [UUID: Handler]()
        let id = UUID()
    }
    private var jobs = [String: Job]()
    private var speculative = [String]()

    private init() {
        memory.totalCostLimit = 96 * 1024 * 1024
        queue.maxConcurrentOperationCount = 3
        queue.qualityOfService = .userInitiated
        warming.maxConcurrentOperationCount = 1
        warming.qualityOfService = .utility
    }

    func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }

    func reset() {
        jobs.values.forEach { $0.work.cancel() }
        jobs.removeAll()
        speculative.removeAll()
        warming.cancelAllOperations()
    }

    func prepare(_ files: [CoverFile]) {
        warming.cancelAllOperations()
        let task = BlockOperation()
        task.addExecutionBlock { [weak task] in
            for file in files {
                guard task?.isCancelled == false else { return }
                autoreleasepool { _ = file.read(prepareOnly: true) }
            }
            CoverFile.trim()
        }
        warming.addOperation(task)
    }

    func request(_ file: CoverFile, token: UUID? = nil, receive: ((UIImage?) -> Void)? = nil) {
        let key = file.key
        if let ready = cached(key) { receive?(ready); return }
        let job = jobs[key] ?? Job()
        if let token, let receive {
            job.clients[token] = receive
            job.work.queuePriority = .veryHigh
            speculative.removeAll { $0 == key }
        }
        guard jobs[key] == nil else { return }
        if token == nil {
            job.work.queuePriority = .low
            speculative.append(key)
            while speculative.count > 32 {
                let old = speculative.removeFirst()
                if let stale = jobs[old], stale.clients.isEmpty {
                    stale.work.cancel()
                    jobs[old] = nil
                }
            }
        }
        jobs[key] = job
        let id = job.id
        job.work.addExecutionBlock {
            let image = autoreleasepool { file.read() }
            DispatchQueue.main.async {
                CoverPool.shared.finish(key, id: id, image: image)
            }
        }
        queue.addOperation(job.work)
    }

    private func finish(_ key: String, id: UUID, image: UIImage?) {
        guard let job = jobs[key], job.id == id else { return }
        jobs[key] = nil
        speculative.removeAll { $0 == key }
        if let image, let cg = image.cgImage {
            memory.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        }
        for handler in job.clients.values { handler(image) }
    }

    func cancel(_ key: String, token: UUID) {
        guard let job = jobs[key] else { return }
        job.clients[token] = nil
        if job.clients.isEmpty && !job.work.isExecuting {
            jobs[key] = nil
            job.work.cancel()
        }
    }
}

struct ShelfCover: View {
    let book: OfflineBook
    @EnvironmentObject var shelf: OfflineShelf

    var body: some View {
        Color.secondary.opacity(0.12).aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let file = shelf.coverFiles[book.id] {
                    CoverBitmap(file: file).id(file.key)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .allowsHitTesting(false)
    }
}

private struct CoverBitmap: View {
    let file: CoverFile
    @State private var token = UUID()
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            if let ready = image ?? CoverPool.shared.cached(file.key) {
                Image(uiImage: ready).resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .onAppear {
            CoverPool.shared.request(file, token: token) { image = $0 }
        }
        .onDisappear {
            CoverPool.shared.cancel(file.key, token: token)
            image = nil
        }
    }
}
