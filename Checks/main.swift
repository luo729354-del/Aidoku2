import Foundation
import ImageIO
import CoreGraphics

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }

func touch(_ path: String) throws {
    try Data([1, 2, 3]).write(to: root.appendingPathComponent(path))
}

for folder in ["单章节", "第2话", "第10话", "空", "说明", "单章节/目录.jpg", ".隐藏"] {
    try fm.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
}
for file in ["cover.jpg", "单章节/10.PNG", "单章节/2.webp", "单章节/1.jpg",
             "单章节/.0.jpg", "单章节/说明.txt", "单章节/目录.jpg/1.jpg", "第2话/1.jpeg",
             "第10话/1.JPG", "说明/书名.txt", "附录.ZIP", "番外.cbz", ".隐藏/1.jpg"] {
    try touch(file)
}
let chapters = try LocalImageFolder.chapters(in: root, archives: ["zip", "cbz"]).map { $0.lastPathComponent }
precondition(Set(chapters) == Set(["单章节", "第2话", "第10话", "附录.ZIP", "番外.cbz"]))
precondition(chapters.filter { $0.hasPrefix("第") } == ["第2话", "第10话"])
let pages = try LocalImageFolder.pages(in: root.appendingPathComponent("单章节"))
precondition(pages.map { $0.lastPathComponent } == ["1.jpg", "2.webp", "10.PNG"])
for page in pages {
    let data = try Data(contentsOf: page)
    precondition(data == Data([1, 2, 3]))
}
print("Image folder checks passed")

// Use a real JPEG to check lookup, path reconstruction and ImageIO together.
let documents = root.appendingPathComponent("Documents", isDirectory: true)
let local = documents.appendingPathComponent("Local", isDirectory: true)
let book = local.appendingPathComponent("漫画 A #1 100% [测试] ?", isDirectory: true)
try fm.createDirectory(at: book, withIntermediateDirectories: true)
let jpeg = book.appendingPathComponent("cover.jpg")
let bitmap = CGContext(data: nil, width: 60, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
bitmap.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
bitmap.fill(CGRect(x: 0, y: 0, width: 60, height: 80))
let destination = CGImageDestinationCreateWithURL(jpeg as CFURL, "public.jpeg" as CFString, 1, nil)!
CGImageDestinationAddImage(destination, bitmap.makeImage()!, nil)
precondition(CGImageDestinationFinalize(destination))
let address = LocalCover.find(in: book)!
let restored = LocalCover.file(for: URL(string: address)!, documents: documents)!
// macOS can enumerate /var via /private/var. Check identity, not URL spelling.
func verifyCover(_ actual: URL, expected: URL) throws {
    let a = try fm.attributesOfItem(atPath: actual.path)
    let b = try fm.attributesOfItem(atPath: expected.path)
    for key in [FileAttributeKey.systemNumber, FileAttributeKey.systemFileNumber] {
        guard let left = a[key] as? NSNumber, let right = b[key] as? NSNumber else {
            fatalError("Missing file identity for \(actual.path) or \(expected.path)")
        }
        precondition(left == right, "Wrong cover: \(actual.path), expected \(expected.path)")
    }
}
try verifyCover(restored, expected: jpeg)
let thumb = LocalCover.thumbnail(restored, pixels: 40)!
precondition(thumb.height > 0 && thumb.height <= 40 && thumb.width < thumb.height)
let alias = root.appendingPathComponent("alternate", isDirectory: false)
try fm.createSymbolicLink(at: alias, withDestinationURL: documents)
let alternate = alias.appendingPathComponent("Local", isDirectory: true).appendingPathComponent(book.lastPathComponent)
precondition(LocalCover.find(in: alternate) == address)
precondition(LocalCover.find(in: book, current: "file:///obsolete/cover.jpg") == address)
precondition(LocalCover.find(in: book, current: address) == address)
try fm.copyItem(at: jpeg, to: book.appendingPathComponent("cover.png"))
let chosen = LocalCover.address(for: book.appendingPathComponent("cover.png"))!
precondition(LocalCover.find(in: book, current: chosen) == chosen)
try fm.removeItem(at: jpeg)
try fm.copyItem(at: book.appendingPathComponent("cover.png"), to: book.appendingPathComponent("Cover.JPG"))
let mixed = LocalCover.find(in: book)!
precondition(URL(string: mixed)?.lastPathComponent == "Cover.JPG")
print("Local cover recovery and JPEG decoding checks passed")

var shelf = ShelfState()
let group = ShelfGroup(name: "测试")
shelf.groups = [group]
shelf.assign(["a", "b", "c"], to: "")
shelf.assign(["b", "a"], to: group.id)
precondition(shelf.order == ["c", "b", "a"])
precondition(shelf.membership.count == 3)
shelf.folded.insert(group.id)
shelf.marks.insert("chapter-id")
let serialized = try JSONEncoder().encode(shelf)
var restoredShelf = try JSONDecoder().decode(ShelfState.self, from: serialized)
precondition(restoredShelf.folded.contains(group.id))
precondition(restoredShelf.membership["a"] == group.id)
restoredShelf.dissolve(group.id)
precondition(restoredShelf.folded.isEmpty && restoredShelf.groups.isEmpty)
precondition(restoredShelf.membership["a"] == "")
restoredShelf.assign(["a"], to: nil)
precondition(restoredShelf.order == ["c", "b"])
precondition(restoredShelf.membership["a"] == nil)
precondition(restoredShelf.marks.contains("chapter-id"))
print("Shelf persistence, manual order, group dissolution and removal checks passed")

let originalRoot = try OfflinePaths.defaultRoot(in: documents)
precondition(originalRoot.lastPathComponent == "Local")
let selected = root.appendingPathComponent("旧版目录", isDirectory: true)
try fm.createDirectory(at: selected, withIntermediateDirectories: true)
let picked = selected.appendingPathComponent("local", isDirectory: true)
try fm.createDirectory(at: picked, withIntermediateDirectories: true)
let detected = try OfflinePaths.defaultRoot(in: selected)
precondition(detected.lastPathComponent == "local")
let empty = try LocalImageFolder.entries(in: detected)
precondition(empty.isEmpty)
let oldBook = picked.appendingPathComponent("已有漫画", isDirectory: true)
let first = oldBook.appendingPathComponent("第01话", isDirectory: true)
try fm.createDirectory(at: first, withIntermediateDirectories: true)
try Data([1]).write(to: first.appendingPathComponent("001.jpg"))
try Data([2]).write(to: oldBook.appendingPathComponent("cover.jpg"))
let bookChapters = try LocalImageFolder.chapters(in: oldBook, archives: ["zip", "cbz"])
precondition(bookChapters.count == 1)
let resolvedChapter = OfflinePaths.resolve("Local/已有漫画/第01话", root: detected)!
let detectedPages = try LocalImageFolder.pages(in: resolvedChapter)
precondition(detectedPages.map { $0.lastPathComponent } == ["001.jpg"])
let oldCover = URL(string: LocalCover.find(in: oldBook)!)!
let resolvedCover = OfflinePaths.cover(oldCover, root: detected)!
try verifyCover(resolvedCover, expected: oldBook.appendingPathComponent("cover.jpg"))
let selectedBytes = try Data(contentsOf: resolvedCover)
precondition(selectedBytes == Data([2]), "Unexpected content in selected Local cover")
precondition(OfflinePaths.resolve("Local/../secret", root: detected) == nil)
print("Existing Local directory, re-scan and selected root checks passed")

// These compile with the same parser and state types that the iPad target uses.
let oldShelfJSON = #"{"groups":[],"membership":{"a":""},"order":["a"],"folded":[],"sort":0,"catalog":["a"],"marks":["x"]}"#
let migrated = try JSONDecoder().decode(ShelfState.self, from: Data(oldShelfJSON.utf8))
precondition(migrated.membership["a"] == "" && migrated.marks.contains("x") && migrated.coverStamps == nil)
let entry = ShelfSearchEntry(key: "a", title: "Sea Side", author: "林月", artist: "星野",
                             tags: ["恋爱", "日常"], summary: "夏天的海边", total: 12, date: Date())
func expectMatch(_ text: String, _ expected: Bool) {
    let actual = ShelfQuery(text).matches(entry, read: 4, added: 20260102)
    precondition(actual == expected, "Unexpected search result for \(text)")
}
expectMatch("", true)
expectMatch("sea 林月", true)
expectMatch("林月,星野", true)
expectMatch("artist:星野 desc:海边", true)
expectMatch("author:星野", false)
expectMatch("author:林月 -tag:日常", false)
expectMatch("title:\"SEA SIDE\" && tag:恋爱", true)
expectMatch("title:'Sea Side' -(tag:冒险 || genre:科幻)", true)
expectMatch("tag:冒险 || author:林月 tag:科幻", false)
expectMatch("tag:冒险 || (tag:日常 && -author:张)", true)
expectMatch("read=4 unread>=8 total<13 added>=2026-01-01", true)
expectMatch("unread>8", false)
expectMatch("artist:\"\"", false)
expectMatch("src:local", true)
print("Shelf search and legacy catalog checks passed")

// A failed first chapter must not hide later chapters or swallow the next error.
let mixedBook = local.appendingPathComponent("合集 #100% [测试] ?", isDirectory: true)
for name in ["第1话", "第50话", "第70话"] {
    try fm.createDirectory(at: mixedBook.appendingPathComponent(name), withIntermediateDirectories: true)
}
for name in ["第50话/050.JPG", "第50话/053.png", "第50话/100.webp", ".nomedia", "cover.jpg", "番外.cbz"] {
    try Data([1]).write(to: mixedBook.appendingPathComponent(name))
}
let items111 = try LocalImageFolder.entries(in: mixedBook)
let removed111 = mixedBook.appendingPathComponent("第1话", isDirectory: true)
try fm.removeItem(at: removed111)
let scan111 = LocalImageFolder.scan(items111, archives: ["cbz"], archiveOK: { _ in
    throw NSError(domain: "ArchiveTest", code: 71)
})
precondition(scan111.files.map { $0.lastPathComponent } == ["第50话"])
precondition(scan111.issues.count == 3)
precondition(scan111.issues.contains { $0.contains("第1话") && $0.contains("[") })
precondition(scan111.issues.contains { $0.contains("番外.cbz") && $0.contains("ArchiveTest 71") })
precondition(scan111.issues.contains { $0.contains("第70话") })
let mixedPages111 = try LocalImageFolder.pages(in: scan111.files[0])
precondition(mixedPages111.map { $0.lastPathComponent } == ["050.JPG", "053.png", "100.webp"])
print("Partial scans, full issue collection and mixed page numbering checks passed")

// Simulate transient empty/error responses for an otherwise readable local chapter.
let readable113 = scan111.files[0]
let retryEmpty113 = try LocalImageFolder.hasPage(in: readable113) { _ in false }
let retryError113 = try LocalImageFolder.hasPage(in: readable113) { _ in
    throw NSError(domain: "ProbeTest", code: 1)
}
let empty113 = try LocalImageFolder.hasPage(in: mixedBook.appendingPathComponent("第70话")) { _ in false }
precondition(retryEmpty113 && retryError113 && !empty113)
print("Reader verification of empty and failed chapter probes passed")
