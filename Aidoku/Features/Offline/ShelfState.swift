import Foundation

struct ShelfGroup: Codable, Identifiable {
    var id = UUID().uuidString
    var name: String
}

struct ShelfState: Codable {
    var groups = [ShelfGroup]()
    var membership = [String: String]()
    var order = [String]()
    var folded = Set<String>()
    var sort = 0
    var catalog: Set<String>?
    var marks = Set<String>()

    mutating func assign(_ ids: [String], to group: String?) {
        let moved = Set(ids)
        order.removeAll { moved.contains($0) }
        if group != nil { order.append(contentsOf: ids) }
        for key in ids { membership[key] = group }
    }

    mutating func dissolve(_ group: String) {
        for key in membership.keys.filter({ membership[$0] == group }) { membership[key] = "" }
        groups.removeAll { $0.id == group }
        folded.remove(group)
    }
}

