import Foundation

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
