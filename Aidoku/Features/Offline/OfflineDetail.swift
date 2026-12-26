import SwiftUI
import AidokuRunner

struct OfflineDetail: View {
    typealias Entry = AidokuRunner.Chapter
    let book: OfflineBook
    @EnvironmentObject var shelf: OfflineShelf
    @State private var chapters = [Entry]()
    @State private var open: Entry?
    @State private var ascending = false
    @State private var filter = 0
    @State private var selected = Set<String>()
    @State private var expanded = false

    private var saved: Bool { shelf.state.membership[book.id] != nil }
    private var history: [String: OfflineProgress] { shelf.records[book.id] ?? [:] }
    private var resume: Entry? {
        let ongoing = chapters.filter { history[$0.key]?.done == false }
        return ongoing.max { (history[$0.key]?.date ?? .distantPast) < (history[$1.key]?.date ?? .distantPast) }
            ?? chapters.last(where: { history[$0.key]?.done != true }) ?? chapters.last
    }
    private var visible: [Entry] {
        let result = chapters.filter {
            switch filter {
            case 1: return history[$0.key]?.done != true
            case 2: return shelf.state.marks.contains($0.key)
            default: return true
            }
        }
        return ascending ? Array(result.reversed()) : result
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                    Divider()
                    chapterBar
                    ForEach(visible, id: \.key) { chapter in
                        chapterRow(chapter)
                    }
                    Color.clear.frame(height: 90)
                }
            }
            if selected.isEmpty, let resume {
                Button { open = resume } label: {
                    Label(history.isEmpty ? "开始阅读" : "继续阅读", systemImage: "play.fill")
                        .font(.headline).foregroundColor(.white)
                        .padding(.horizontal, 24).padding(.vertical, 17)
                        .background(Color.pink).cornerRadius(18).shadow(radius: 4, y: 2)
                }.padding(22)
            }
        }
        .task { chapters = await LocalFileDataManager.shared.fetchChapters(mangaId: book.id) }
        .fullScreenCover(item: $open, onDismiss: { Task { await shelf.refreshHistory() } }) { chapter in
            SwiftUIReaderNavigationController(source: AidokuRunner.Source.local(), manga: readerBook, chapter: chapter)
                .ignoresSafeArea()
        }
    }

    private var readerBook: AidokuRunner.Manga {
        var value = book.manga
        value.chapters = chapters
        return value
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center, spacing: 20) {
                ShelfCover(book: book).frame(maxWidth: 158)
                VStack(alignment: .leading, spacing: 8) {
                    Text(book.manga.title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    if let names = book.manga.authors { Text(names.joined(separator: "、")).font(.headline) }
                    if let artists = book.manga.artists, artists != book.manga.authors {
                        Text(artists.joined(separator: "、"))
                    }
                    Label(book.manga.status == .unknown ? "本地" : book.manga.status.title + " · 本地", systemImage: "folder").font(.subheadline).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Spacer()
                Button {
                    shelf.state.assign([book.id], to: saved ? nil : "")
                } label: {
                    Label(saved ? "已在书架" : "加入书架", systemImage: saved ? "heart.fill" : "heart")
                }
                Spacer()
                Menu {
                    ForEach(shelf.sections) { group in
                        Button { shelf.state.assign([book.id], to: group.id) } label: {
                            if shelf.state.membership[book.id] == group.id { Label(group.name, systemImage: "checkmark") }
                            else { Text(group.name) }
                        }
                    }
                } label: { Label("分组", systemImage: "folder") }
                Spacer()
            }.padding(.vertical, 6)
            if let summary = book.manga.description, !summary.isEmpty {
                Text(summary).lineLimit(expanded ? nil : 3).font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture { expanded.toggle() }
            }
            if let tags = book.manga.tags, !tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(tags.indices, id: \.self) { index in
                            Text(tags[index]).font(.caption).padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.12)).clipShape(Capsule())
                        }
                    }
                }
            }
        }.padding(22).background(
            LinearGradient(colors: [Color.pink.opacity(0.09), .clear], startPoint: .top, endPoint: .center)
        )
    }

    private var chapterBar: some View {
        HStack {
            if selected.isEmpty {
                Text("\(chapters.count) 话").font(.headline)
                Spacer()
                Menu {
                    Picker("筛选", selection: $filter) {
                        Text("全部").tag(0)
                        Text("未读").tag(1)
                        Text("书签").tag(2)
                    }
                    Button("全选") { selected = Set(visible.map(\.key)) }
                } label: { Image(systemName: filter == 0 ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") }
                Button { ascending.toggle() } label: { Image(systemName: ascending ? "arrow.up" : "arrow.down") }
                    .frame(width: 44, height: 44)
            } else {
                Button("取消") { selected.removeAll() }
                Spacer()
                Button("已读") { mark(chapters.filter { selected.contains($0.key) }, read: true) }
                Button("未读") { mark(chapters.filter { selected.contains($0.key) }, read: false) }
            }
        }.padding(.horizontal, 22).frame(height: 56)
    }

    private func mark(_ entries: [Entry], read: Bool) {
        selected.removeAll()
        Task {
            if read {
                await HistoryManager.shared.addHistory(mangaId: book.manga.identifier, chapters: entries)
            } else {
                await HistoryManager.shared.removeHistory(chapterIds: entries.map {
                    ChapterIdentifier(sourceKey: "local", mangaKey: book.id, chapterKey: $0.key)
                })
            }
            await shelf.refreshHistory()
        }
    }

    private func chapterRow(_ entry: Entry) -> some View {
        let progress = history[entry.key]
        let marked = shelf.state.marks.contains(entry.key)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.title ?? "章节").foregroundColor(progress?.done == true ? .secondary : .primary)
                if let p = progress, !p.done {
                    Text("第 \(p.page) / \(p.total) 页").font(.caption).foregroundColor(.secondary)
                }
            }
            Spacer()
            if selected.contains(entry.key) { Image(systemName: "checkmark.circle.fill").foregroundColor(.pink) }
            if marked { Image(systemName: "bookmark.fill").foregroundColor(.pink) }
        }
        .padding(.horizontal, 22).frame(minHeight: 58)
        .background(selected.contains(entry.key) ? Color.pink.opacity(0.12) : .clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if selected.isEmpty { open = entry }
            else if selected.contains(entry.key) { selected.remove(entry.key) }
            else { selected.insert(entry.key) }
        }
        .contextMenu {
            Button("多选") { selected.insert(entry.key) }
            Button(marked ? "取消书签" : "添加书签") { shelf.toggle(entry.key) }
            Button(progress?.done == true ? "标记未读" : "标记已读") { mark([entry], read: progress?.done != true) }
            Button("此前章节标记已读") { mark(Array(chapters.drop(while: { $0.key != entry.key }).dropFirst()), read: true) }
        }
    }
}
