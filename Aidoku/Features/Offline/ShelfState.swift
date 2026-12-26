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
    // Optional to keep existing 1.0 shelf files decodable.
    var addedDays: [String: Int]?
    var storageID: String?
    var coverStamps: [String: String]?

    mutating func assign(_ ids: [String], to group: String?) {
        let moved = Set(ids)
        order.removeAll { moved.contains($0) }
        if group != nil { order.append(contentsOf: ids) }
        var dates = addedDays ?? [:]
        let today = ShelfSearchEntry.day(Date())
        for key in ids {
            if group == nil { dates[key] = nil }
            else if membership[key] == nil { dates[key] = today }
            membership[key] = group
        }
        addedDays = dates
    }

    mutating func dissolve(_ group: String) {
        for key in membership.keys.filter({ membership[$0] == group }) { membership[key] = "" }
        groups.removeAll { $0.id == group }
        folded.remove(group)
    }
}

