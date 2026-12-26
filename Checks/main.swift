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
