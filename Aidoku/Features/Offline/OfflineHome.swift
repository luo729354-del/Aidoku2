import UniformTypeIdentifiers
import SwiftUI
import AidokuRunner

struct OfflineHome: View {
    @State private var tab = 0
    @Environment(\.scenePhase) private var phase
    @StateObject private var shelf = OfflineShelf.shared
    @AppStorage("Offline.appearance") var style = 0
    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                ShelfGrid(local: false).tabItem { Label("书架", systemImage: "books.vertical.fill") }.tag(0)
                ShelfGrid(local: true).tabItem { Label("本地", systemImage: "folder.fill") }.tag(1)
                history.tabItem { Label("历史", systemImage: "clock.fill") }.tag(2)
                preferences.tabItem { Label("设置", systemImage: "gearshape.fill") }.tag(3)
            }
            .allowsHitTesting(shelf.detail == nil)
            .accessibilityHidden(shelf.detail != nil)
            if let book = shelf.detail {
                Color.black.opacity(0.42).ignoresSafeArea().onTapGesture { shelf.detail = nil }
                GeometryReader { geo in
                    OfflineDetail(book: book)
                        .frame(width: geo.size.width * (geo.size.width < 550 ? 0.94 : 0.85),
                               height: geo.size.height * 0.84)
                        .background(Color(uiColor: .systemBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .shadow(radius: 20)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                .id(book.id)
            }
        }
        .environmentObject(shelf)
        .tint(.pink)
        .preferredColorScheme(style == 0 ? nil : (style == 1 ? .light : .dark))
        .task { await shelf.start() }
        .onChange(of: tab) { value in
            if value == 1 && !shelf.busy { Task { await shelf.reload() } }
        }
        .onChange(of: phase) { value in
            if value == .active && tab == 1 && shelf.detail == nil && !shelf.busy {
                Task { await shelf.reload() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .historySet)) { _ in Task { await shelf.refreshHistory() } }
        .onReceive(NotificationCenter.default.publisher(for: .historyAdded)) { _ in Task { await shelf.refreshHistory() } }
        .alert("本地书库", isPresented: Binding(get: { shelf.problem != nil }, set: { if !$0 { shelf.problem = nil } })) {
            Button("好") { shelf.problem = nil }
        } message: { Text(shelf.problem ?? "") }
    }

    private var history: some View {
        NavigationView {
            List(shelf.books.filter { shelf.records[$0.id]?.isEmpty == false }
                .sorted { shelf.last($0.id) > shelf.last($1.id) }) { book in
                Button { shelf.detail = book } label: {
                    HStack(spacing: 16) {
                        ShelfCover(book: book).frame(width: 62)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(book.manga.title).font(.headline).foregroundColor(.primary)
                            Text(shelf.last(book.id), style: .date).foregroundColor(.secondary)
                        }
                    }
                }
            }.navigationTitle("历史")
        }.navigationViewStyle(.stack)
    }

    @AppStorage("Offline.columns") var columns = 5
    @AppStorage("Reader.readingMode") var mode = "auto"
    @AppStorage("Reader.cropBorders") var crop = false
    private var preferences: some View {
        NavigationView {
            Form {
                Section("外观") {
                    Picker("主题", selection: $style) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }
                    Stepper("竖屏每行 \(columns) 本", value: $columns, in: 2...9)
                }
                Section("阅读") {
                    Picker("默认阅读模式", selection: $mode) {
                        Text("自动").tag("auto")
                        Text("从右向左").tag("rtl")
                        Text("从左向右").tag("ltr")
                        Text("纵向翻页").tag("vertical")
                        Text("条漫").tag("webtoon")
                        Text("连续滚动").tag("continuous")
                    }
                    Toggle("裁剪白边", isOn: $crop)
                }
                Section("本地文件") {
                    Text("在「本地」页选择原 Local 文件夹，或使用「我的 iPad / Aidoku2 / Local」。移出书架不会删除文件。")
                }
            }.navigationTitle("设置")
        }.navigationViewStyle(.stack)
    }
}

private struct ShelfGrid: View {
    let local: Bool
    @EnvironmentObject var shelf: OfflineShelf
    @AppStorage("Offline.columns") var columns = 5
    @State private var query = ""
    @State private var selection = Set<String>()
    @State private var onlyNew = false
    @State private var managing = false
    @State private var sorting: ShelfGroup?
    @State private var localSort = 0
    @State private var picking = false

    private var results: [OfflineBook] {
        let list = shelf.books.filter { book in
            let saved = shelf.state.membership[book.id] != nil
            guard local ? (!onlyNew || !saved) : saved else { return false }
            return query.isEmpty || book.manga.title.localizedCaseInsensitiveContains(query)
                || book.manga.authors?.joined().localizedCaseInsensitiveContains(query) == true
        }
        switch local ? localSort : shelf.state.sort {
        case 1: return list.sorted { $0.manga.title.localizedStandardCompare($1.manga.title) == .orderedAscending }
        case 2: return list.sorted { shelf.last($0.id) > shelf.last($1.id) }
        case 3: return list
        default:
            if local { return list }
            let index = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            return shelf.state.order.compactMap { index[$0] }
        }
    }

    var body: some View {
        NavigationView {
            GeometryReader { geo in
                let count = min(max(2, Int(geo.size.width / 105)), columns + (geo.size.width > geo.size.height ? 2 : 0))
                let grid = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count)
                let list = results
                let grouped = Dictionary(grouping: list) { shelf.state.membership[$0.id] ?? "" }
                ScrollView {
                    if local { directoryPanel }
                    LazyVGrid(columns: grid, spacing: 17) {
                        if local || !query.isEmpty {
                            tiles(list)
                        } else {
                            ForEach(shelf.sections) { group in
                                let items = grouped[group.id] ?? []
                                Section {
                                    if !shelf.state.folded.contains(group.id) { tiles(items) }
                                } header: { heading(group, count: items.count) }
                            }
                        }
                    }.padding(16)
                    if shelf.busy && !local { ProgressView("正在读取本地书目…") }
                    else if list.isEmpty && !shelf.busy && (!local || !shelf.books.isEmpty) {
                        Text(local ? "没有符合当前搜索或筛选条件的漫画。" : "暂无漫画，请从本地加入书架。")
                            .foregroundColor(.secondary).padding()
                    }
                }
                .refreshable { if local { await shelf.reload() } }
            }
            .navigationTitle(selection.isEmpty ? (local ? "本地" : "书架") : "已选 \(selection.count) 本")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "漫画名称或作者")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !selection.isEmpty { Button("取消") { selection.removeAll() } }
                    else if !local { Button { managing = true } label: { Label("管理分组", systemImage: "folder.badge.plus") } }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if selection.isEmpty { options }
                    else {
                        HStack {
                            Button("全选") { selection = Set(results.map(\.id)) }
                            Menu("移动到") {
                                ForEach(shelf.sections) { group in
                                    Button(group.name) { move(group.id) }
                                }
                                if !local { Button("移出书架", role: .destructive) { move(nil) } }
                            }
                        }
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    query = ""
                    onlyNew = false
                    selection.removeAll()
                    Task { await shelf.selectDirectory(url) }
                case .failure(let error):
                    shelf.problem = error.localizedDescription
                }
            }
            .sheet(isPresented: $managing) { ShelfOrganizer(group: nil).environmentObject(shelf) }
            .sheet(item: $sorting) { ShelfOrganizer(group: $0).environmentObject(shelf) }
        }.navigationViewStyle(.stack)
    }

    private var directoryPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(shelf.directoryName, systemImage: "folder").font(.subheadline.weight(.medium))
            if shelf.busy { ProgressView("正在扫描漫画…") }
            else {
                Text(shelf.report).font(.footnote).foregroundColor(.secondary)
                if shelf.books.isEmpty {
                    Text("请选择包含所有漫画的 Local 目录。每本漫画下应有章节文件夹，章节内放图片。")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 16) {
                Button("选择 Local") { picking = true }
                Button("重新扫描") {
                    query = ""
                    onlyNew = false
                    Task { await shelf.reload() }
                }
                if shelf.customRoot || shelf.books.isEmpty {
                    Button("默认目录") {
                        query = ""
                        onlyNew = false
                        selection.removeAll()
                        Task { await shelf.useDefault() }
                    }
                }
            }.font(.subheadline).disabled(shelf.busy)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(Color(uiColor: .secondarySystemBackground)).cornerRadius(12)
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var options: some View {
        Menu {
            if local {
                Toggle("仅未加入书架", isOn: $onlyNew)
                Button("刷新本地书目") { Task { await shelf.reload() } }
            }
            Picker("排序", selection: local ? $localSort : $shelf.state.sort) {
                if !local { Text("手动排列").tag(0) }
                Text("名称").tag(1)
                Text("最近阅读").tag(2)
                Text("添加时间").tag(local ? 0 : 3)
            }
            Button("全选") { selection = Set(results.map(\.id)) }
        } label: { Label("排序和筛选", systemImage: "line.3.horizontal.decrease.circle") }
    }

    private func move(_ target: String?) {
        let keys = results.map(\.id).filter { selection.contains($0) }
        shelf.state.assign(keys, to: target)
        selection.removeAll()
    }

    private func heading(_ group: ShelfGroup, count: Int) -> some View {
        HStack {
            Button {
                if shelf.state.folded.contains(group.id) { shelf.state.folded.remove(group.id) }
                else { shelf.state.folded.insert(group.id) }
            } label: {
                HStack {
                    Image(systemName: shelf.state.folded.contains(group.id) ? "chevron.right" : "chevron.down")
                    Text(group.name).font(.headline).foregroundColor(.primary)
                    Text("\(count)").foregroundColor(.secondary)
                    Spacer()
                }.frame(height: 44).contentShape(Rectangle())
            }
            Button { sorting = group } label: { Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44) }
        }
    }

    private func tiles(_ list: [OfflineBook]) -> some View {
        ForEach(list) { book in
            let saved = shelf.state.membership[book.id] != nil
            let selected = selection.contains(book.id)
            let unread = book.count - (shelf.records[book.id]?.values.filter { $0.done }.count ?? 0)
            VStack(alignment: .leading, spacing: 6) {
                ShelfCover(book: book)
                    .overlay(alignment: .topLeading) {
                        if selected { badge("✓") }
                        else if local && saved { badge("已收藏") }
                        else if !local && unread > 0 { badge(String(unread)) }
                    }.opacity(selected ? 0.65 : 1)
                Text(book.manga.title).font(.subheadline.weight(.medium)).lineLimit(2)
            }
            .contentShape(Rectangle())
            .gesture(LongPressGesture(minimumDuration: 0.4).exclusively(before: TapGesture()).onEnded { event in
                switch event {
                case .first: selection.insert(book.id)
                case .second:
                    if selection.isEmpty { shelf.detail = book }
                    else if selected { selection.remove(book.id) }
                    else { selection.insert(book.id) }
                }
            })
        }
    }
    private func badge(_ label: String) -> some View {
        Text(label).font(.caption.bold()).foregroundColor(.white).padding(5)
            .background(Color.pink).cornerRadius(6).padding(4)
    }
}
