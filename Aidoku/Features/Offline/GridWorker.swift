import Foundation

struct GridRequest: Equatable, Sendable {
    let revision: Int
    let local: Bool
    let query: String
    let onlyNew: Bool
    let sort: Int
}

struct GridSnapshot {
    var list = [OfflineBook]()
    var grouped = [String: [OfflineBook]]()
    var searching = false
    var positions = [String: Int]()
}

actor GridWorker {
    func make(_ request: GridRequest, books: [OfflineBook], state: ShelfState,
              read: [String: Int], dates: [String: Date]) throws -> GridSnapshot {
        let searching = !request.query.isEmpty
        let query = ShelfQuery(request.query)
        var list = [OfflineBook]()
        for book in books {
            try Task.checkCancellation()
            let saved = state.membership[book.id] != nil
            if request.local ? (request.onlyNew && saved) : !saved { continue }
            let added = request.local ? nil : state.addedDays?[book.id]
            if !searching || query.matches(book.search, read: read[book.id] ?? 0, added: added) { list.append(book) }
        }
        try Task.checkCancellation()
        switch request.sort {
        case 1: list.sort { $0.manga.title.localizedStandardCompare($1.manga.title) == .orderedAscending }
        case 2: list.sort { (dates[$0.id] ?? .distantPast) > (dates[$1.id] ?? .distantPast) }
        case 0 where !request.local:
            let byKey = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
            list = state.order.compactMap { byKey[$0] }
        case 3 where !request.local:
            list.sort { (state.addedDays?[$0.id] ?? $0.search.indexed) > (state.addedDays?[$1.id] ?? $1.search.indexed) }
        default: break
        }
        try Task.checkCancellation()
        var result = GridSnapshot(list: list, searching: searching)
        if !request.local && !searching {
            result.grouped = Dictionary(grouping: list) { state.membership[$0.id] ?? "" }
            for items in result.grouped.values {
                for (i, item) in items.enumerated() { result.positions[item.id] = i }
            }
        } else {
            for (i, item) in list.enumerated() { result.positions[item.id] = i }
        }
        return result
    }
}
