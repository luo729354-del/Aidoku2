import SwiftUI

struct ShelfOrganizer: View {
    let group: ShelfGroup?
    @EnvironmentObject var shelf: OfflineShelf
    @Environment(\.dismiss) var dismiss
    @State private var name = ""
    @State private var editing: String?
    @State private var pending: ShelfGroup?
    @State private var keys = [String]()

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationView {
            List {
                if let group {
                    let titles = Dictionary(uniqueKeysWithValues: shelf.books.map { ($0.id, $0.manga.title) })
                    Section("拖动调整顺序，保存后书架将切换为手动排列") {
                        ForEach(keys, id: \.self) { key in Text(titles[key] ?? key) }
                            .onMove { keys.move(fromOffsets: $0, toOffset: $1) }
                    }.onAppear { keys = shelf.state.order.filter { shelf.state.membership[$0] == group.id && titles[$0] != nil } }
                } else {
                    HStack {
                        TextField("分组名称", text: $name)
                        Button(editing == nil ? "新建" : "保存") {
                            if let id = editing, let i = shelf.state.groups.firstIndex(where: { $0.id == id }) {
                                shelf.state.groups[i].name = clean
                            } else { shelf.state.groups.append(ShelfGroup(name: clean)) }
                            name = ""
                            editing = nil
                        }
                        .disabled(clean.isEmpty || shelf.sections.contains { $0.name == clean && $0.id != editing })
                    }
                    ForEach(shelf.state.groups) { item in
                        HStack {
                            Text(item.name)
                            Spacer()
                            Button { editing = item.id; name = item.name } label: { Image(systemName: "pencil") }
                            Button { pending = item } label: { Image(systemName: "trash").foregroundColor(.red) }
                        }.buttonStyle(.borderless)
                    }.onMove { shelf.state.groups.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(group?.name ?? "管理分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if let group {
                            var state = shelf.state
                            state.assign(keys, to: group.id)
                            state.sort = 0
                            shelf.state = state
                        }
                        dismiss()
                    }
                }
            }
            .alert(item: $pending) { item in
                Alert(title: Text("解散「\(item.name)」？"), message: Text("漫画将回到未分组。"),
                      primaryButton: .destructive(Text("解散")) {
                        shelf.state.dissolve(item.id)
                        editing = nil
                        name = ""
                      }, secondaryButton: .cancel(Text("取消")))
            }
        }.navigationViewStyle(.stack)
    }
}
