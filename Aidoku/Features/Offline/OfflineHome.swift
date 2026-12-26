import UIKit
import UniformTypeIdentifiers
import SwiftUI
import AidokuRunner

struct OfflineHome: View {
    @State private var picking = false
    @StateObject private var shelf = OfflineShelf.shared
    @AppStorage("Offline.appearance") var style = 0
    var body: some View {
        ZStack {
            TabView {
                ShelfGrid(local: false).modifier(OfflineTabBackground()).tabItem { Label("书架", systemImage: "books.vertical.fill") }.tag(0)
                ShelfGrid(local: true).modifier(OfflineTabBackground()).tabItem { Label("本地", systemImage: "folder.fill") }.tag(1)
                history.modifier(OfflineTabBackground()).tabItem { Label("历史", systemImage: "clock.fill") }.tag(2)
                preferences.modifier(OfflineTabBackground()).tabItem { Label("设置", systemImage: "gearshape.fill") }.tag(3)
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
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { Task { await shelf.selectDirectory(url) } }
            case .failure(let error):
                shelf.problem = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .historySet)) { _ in Task { await shelf.refreshHistory() } }
        .onReceive(NotificationCenter.default.publisher(for: .historyAdded)) { _ in Task { await shelf.refreshHistory() } }
        .alert("本地书库", isPresented: Binding(get: { shelf.problem != nil }, set: { if !$0 { shelf.problem = nil } })) {
            Button("好") { shelf.problem = nil }
        } message: { Text(shelf.problem ?? "") }
    }

    private var history: some View {
        OfflineNavigation {
            List(shelf.recent) { book in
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
        }
    }

    @AppStorage("Offline.columns") var columns = 5
    @AppStorage("Reader.readingMode") var mode = "auto"
    @AppStorage("Reader.cropBorders") var crop = false
    private var preferences: some View {
        OfflineNavigation {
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
                    Text(shelf.directoryName).font(.subheadline).foregroundColor(.secondary)
                    Button("选择 Local 文件夹") { picking = true }
                    Button("使用默认目录") { Task { await shelf.useDefault() } }
                    if !shelf.report.isEmpty { Text(shelf.report).font(.footnote).foregroundColor(.secondary) }
                    if !shelf.scanIssues.isEmpty {
                        NavigationLink {
                            ScanIssueList(issues: shelf.scanIssues)
                        } label: {
                            Text("扫描异常记录（\(shelf.scanIssues.count) 条）")
                        }
                    }
                    Text("更换目录或复制漫画后，请到本地页下拉刷新。").font(.footnote).foregroundColor(.secondary)
                }.disabled(shelf.busy)
            }.navigationTitle("设置")
        }
    }
}

// One independent navigation stack per tab. Changing tabs must not switch
// between large and inline titles or reset a grid's scroll/search state.
private struct OfflineNavigation<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        if #available(iOS 16.0, *) {
            NavigationStack {
                content
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarBackground(Color(uiColor: .systemBackground), for: .navigationBar)
                    .toolbarBackground(.visible, for: .navigationBar)
            }
        } else {
            NavigationView {
                content.navigationBarTitleDisplayMode(.inline)
            }
            .navigationViewStyle(.stack)
        }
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
    @State private var snapshot = GridSnapshot()
    @State private var applied: GridRequest?

    private var request: GridRequest {
        GridRequest(revision: shelf.revision, local: local, query: query.trimmingCharacters(in: .whitespacesAndNewlines),
                    onlyNew: onlyNew, sort: local ? localSort : shelf.state.sort)
    }

    private func rebuild(_ input: GridRequest) async {
        do {
            if !input.query.isEmpty && input.query != applied?.query {
                try await Task.sleep(nanoseconds: 180_000_000)
            }
            let next = try await shelf.grid(input)
            try Task.checkCancellation()
            guard input == request else { return }
            snapshot = next
            applied = input
            if !selection.isEmpty { selection.formIntersection(next.list.map(\.id)) }
        } catch is CancellationError {
            return
        } catch { shelf.problem = error.localizedDescription }
    }

    var body: some View {
        OfflineNavigation {
            GeometryReader { geo in
                let count = min(max(2, Int(geo.size.width / 105)), columns + (geo.size.width > geo.size.height ? 2 : 0))
                let grid = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count)
                let list = snapshot.list
                let grouped = snapshot.grouped
                ScrollView {
                    LazyVGrid(columns: grid, spacing: 17) {
                        if local || snapshot.searching {
                            tiles(list, columns: count)
                        } else {
                            ForEach(shelf.sections) { group in
                                let items = grouped[group.id] ?? []
                                Section {
                                    if !shelf.state.folded.contains(group.id) { tiles(items, columns: count) }
                                } header: { heading(group, count: items.count) }
                            }
                        }
                    }
                    .padding(16)
                    .frame(minHeight: local && list.isEmpty && shelf.books.isEmpty ? geo.size.height + 1 : nil, alignment: .top)
                    if list.isEmpty && !shelf.busy && applied == request && (!local || !shelf.books.isEmpty) {
                        Text(snapshot.searching || local ? "没有符合条件的漫画" : "暂无漫画，请从本地加入书架。")
                            .foregroundColor(.secondary).padding()
                    }
                }
                .modifier(LocalPullRefresh(local: local, shelf: shelf))
            }
            .task(id: request) { await rebuild(request) }
            .onChange(of: query) { _ in selection.removeAll() }
            .onChange(of: onlyNew) { _ in selection.removeAll() }
            .navigationTitle(selection.isEmpty ? (local ? "本地" : "书架") : "已选 \(selection.count) 本")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "书名、作者、画师、标签或简介")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if !selection.isEmpty { Button("取消") { selection.removeAll() } }
                    else if !local { Button { managing = true } label: { Label("管理分组", systemImage: "folder.badge.plus") } }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if selection.isEmpty { options }
                    else {
                        HStack {
                            Button("全选") { selection = Set(snapshot.list.map(\.id)) }.disabled(applied != request)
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
            .sheet(isPresented: $managing) { ShelfOrganizer(group: nil).environmentObject(shelf) }
            .sheet(item: $sorting) { ShelfOrganizer(group: $0).environmentObject(shelf) }
        }
    }

    private var options: some View {
        Menu {
            if local {
                Toggle("仅未加入书架", isOn: $onlyNew)
            }
            Picker("排序", selection: local ? $localSort : $shelf.state.sort) {
                if !local { Text("手动排列").tag(0) }
                Text("名称").tag(1)
                Text("最近阅读").tag(2)
                Text("添加时间").tag(local ? 0 : 3)
            }
            Button("全选") { selection = Set(snapshot.list.map(\.id)) }.disabled(applied != request)
        } label: { Label("排序和筛选", systemImage: "line.3.horizontal.decrease.circle") }
    }

    private func move(_ target: String?) {
        let keys = snapshot.list.map(\.id).filter { selection.contains($0) }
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

    private func tiles(_ list: [OfflineBook], columns: Int) -> some View {
        ForEach(list) { book in
            let saved = shelf.state.membership[book.id] != nil
            let selected = selection.contains(book.id)
            let unread = local ? 0 : book.count - (shelf.readCounts[book.id] ?? 0)
            VStack(alignment: .leading, spacing: 6) {
                ShelfCover(book: book)
                    .overlay(alignment: .topLeading) {
                        if selected { badge("✓") }
                        else if local && saved { badge("已收藏") }
                        else if !local && unread > 0 { badge(String(unread)) }
                    }.opacity(selected ? 0.65 : 1)
                Text(book.manga.title).font(.subheadline.weight(.medium)).lineLimit(2)
            }
            .overlay {
                TileButton(title: book.manga.title, selected: selected, tap: {
                    guard applied?.query == request.query else { return }
                    if selection.isEmpty { shelf.detail = book }
                    else if selected { selection.remove(book.id) }
                    else { selection.insert(book.id) }
                }, hold: {
                    if applied?.query == request.query { selection.insert(book.id) }
                })
            }
            .onAppear {
                guard let i = snapshot.positions[book.id], i % columns == 0 else { return }
                for row in [-2, -1, 1, 2, 3] {
                    let start = i + row * columns
                    guard start >= 0, start < list.count else { continue }
                    for neighbor in list[start..<min(start + columns, list.count)] {
                        if let file = shelf.coverFiles[neighbor.id] { CoverPool.shared.request(file) }
                    }
                }
            }
        }
    }
    private func badge(_ label: String) -> some View {
        Text(label).font(.caption.bold()).foregroundColor(.white).padding(5)
            .background(Color.pink).cornerRadius(6).padding(4)
    }
}

private struct LocalPullRefresh: ViewModifier {
    let local: Bool
    let shelf: OfflineShelf

    @ViewBuilder
    func body(content: Content) -> some View {
        if local {
            content.refreshable { await shelf.refreshFromDisk() }
        } else {
            content
        }
    }
}

// Let UIScrollView cancel a touch as soon as a pan begins. A recognized long press
// cancels the button's touchUpInside, so releasing after selection never opens a book.
@MainActor
private struct TileButton: UIViewRepresentable {
    let title: String
    let selected: Bool
    let tap: () -> Void
    let hold: () -> Void

    @MainActor
    final class Coordinator: NSObject {
        var parent: TileButton
        init(_ parent: TileButton) { self.parent = parent }
        @objc func activate() { parent.tap() }
        @objc func selectBook(_ sender: UILongPressGestureRecognizer) {
            if sender.state == .began { parent.hold() }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> UIButton {
        let button = TileHitArea(frame: .zero)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentHuggingPriority(.defaultLow, for: .vertical)
        button.addTarget(context.coordinator, action: #selector(Coordinator.activate), for: .touchUpInside)
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.selectBook(_:)))
        hold.minimumPressDuration = 0.4
        hold.cancelsTouchesInView = true
        hold.allowableMovement = 8
        button.addGestureRecognizer(hold)
        return button
    }
    @available(iOS 16, *)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIButton, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateUIView(_ uiView: UIButton, context: Context) {
        context.coordinator.parent = self
        uiView.accessibilityLabel = title
        uiView.accessibilityTraits = selected ? [.button, .selected] : [.button]
    }
}

// An untitled UIButton otherwise advertises a small intrinsic size inside an overlay.
private final class TileHitArea: UIButton {
    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }
}


private struct ScanIssueList: View {
    let issues: [String]

    var body: some View {
        List(issues.indices, id: \.self) { index in
            Text(issues[index]).font(.callout).textSelection(.enabled)
        }
        .navigationTitle("扫描异常记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("复制全部") {
                UIPasteboard.general.string = issues.joined(separator: "\n")
            }
        }
    }
}

private struct OfflineTabBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 16.0, *) {
            content
                .toolbarBackground(scheme == .dark ? Color.black : Color.white, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        } else {
            content
        }
    }
}
