import Foundation

struct ShelfSearchEntry: Sendable {
    let key: String
    let fields: [String: String]
    let total: Int
    let indexed: Int

    static func normalize(_ input: String) -> String {
        input.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .precomposedStringWithCanonicalMapping
    }

    static func day(_ date: Date) -> Int {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    init(key: String, title: String, author: String, artist: String, tags: [String], summary: String, total: Int, date: Date) {
        self.key = key
        self.total = total
        indexed = Self.day(date)
        fields = ["title": title, "author": author, "artist": artist, "genre": tags.joined(separator: "\n"),
                  "description": summary, "source": "本地\nlocal"].mapValues(Self.normalize)
    }
}

// Whitespace and commas are implicit AND. Parse once per query, not once per book.
indirect enum ShelfQuery: Sendable {
    case all([ShelfQuery]), any([ShelfQuery]), not(ShelfQuery)
    case text(String?, String), number(String, String, Int)

    init(_ input: String) {
        var parser = ShelfParser(input)
        self = parser.expression(depth: 0)
    }

    func matches(_ entry: ShelfSearchEntry, read: Int, added: Int? = nil) -> Bool {
        switch self {
        case .all(let children): return children.allSatisfy { $0.matches(entry, read: read, added: added) }
        case .any(let children): return children.contains { $0.matches(entry, read: read, added: added) }
        case .not(let term): return !term.matches(entry, read: read, added: added)
        case .text(let field, let term):
            if let field {
                let value = entry.fields[field] ?? ""
                return term.isEmpty ? value.isEmpty : value.contains(term)
            }
            return term.isEmpty || entry.fields.values.contains { $0.contains(term) }
        case .number(let field, let op, let limit):
            let n: Int
            switch field {
            case "read": n = read
            case "unread": n = max(0, entry.total - read)
            case "added": n = added ?? entry.indexed
            default: n = entry.total
            }
            switch op {
            case ">": return n > limit
            case "<": return n < limit
            case ">=": return n >= limit
            case "<=": return n <= limit
            default: return n == limit
            }
        }
    }
}

private struct ShelfParser {
    private enum Token {
        case left, right, either, negate, atom(ShelfQuery)
    }
    private var tokens: [Token] = []
    private var cursor = 0

    init(_ input: String) {
        let normalized = ShelfSearchEntry.normalize(input)
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "‘", with: "'").replacingOccurrences(of: "’", with: "'")
        var rest = normalized[...]
        while let c = rest.first {
            if c.isWhitespace || c == "," { rest.removeFirst(); continue }
            if rest.hasPrefix("&&") { rest = rest.dropFirst(2); continue }
            if rest.hasPrefix("||") { rest = rest.dropFirst(2); tokens.append(.either); continue }
            if c == "(" { rest.removeFirst(); tokens.append(.left); continue }
            if c == ")" { rest.removeFirst(); tokens.append(.right); continue }
            if c == "-" { rest.removeFirst(); tokens.append(.negate); continue }
            var word = ""
            let literal = c == "\"" || c == "'"
            while let ch = rest.first {
                if ch.isWhitespace || ",()".contains(ch) || rest.hasPrefix("&&") || rest.hasPrefix("||") { break }
                rest.removeFirst()
                if (ch == "\"" || ch == "'") && (word.isEmpty || ":=<>".contains(word.last ?? " ")) {
                    while let x = rest.first, x != ch { word.append(rest.removeFirst()) }
                    if !rest.isEmpty { rest.removeFirst() }
                    break
                }
                word.append(ch)
            }
            tokens.append(.atom(literal ? .text(nil, word) : Self.term(word)))
        }
    }

    private static func term(_ word: String) -> ShelfQuery {
        let aliases = ["title": "title", "author": "author", "artist": "artist", "description": "description",
                       "desc": "description", "genre": "genre", "tag": "genre", "source": "source", "src": "source"]
        if let i = word.firstIndex(of: ":"), let field = aliases[String(word[..<i])] {
            return .text(field, String(word[word.index(after: i)...]))
        }
        if let i = word.firstIndex(where: { "<>=".contains($0) }) {
            let name = String(word[..<i])
            let op = String(word[i...].prefix { "<>=".contains($0) })
            let raw = String(word[i...].dropFirst(op.count))
            if ["total", "read", "unread", "added"].contains(name), ["=", "<=", ">=", ">", "<"].contains(op),
               let n = Int(name == "added" ? raw.replacingOccurrences(of: "-", with: "") : raw) {
                return .number(name, op, n)
            }
        }
        return .text(nil, word)
    }

    mutating func expression(depth: Int) -> ShelfQuery {
        var alternatives = [ShelfQuery]()
        var terms = [ShelfQuery]()
        var negative = false
        parse: while cursor < tokens.count {
            let token = tokens[cursor]
            cursor += 1
            let term: ShelfQuery
            switch token {
            case .right:
                if depth > 0 { break parse }
                continue
            case .left:
                guard depth < 32 else { continue }
                term = expression(depth: depth + 1)
            case .either:
                if !terms.isEmpty { alternatives.append(.all(terms)); terms = [] }
                negative = false
                continue
            case .negate: negative.toggle(); continue
            case .atom(let query): term = query
            }
            terms.append(negative ? .not(term) : term)
            negative = false
        }
        if !terms.isEmpty { alternatives.append(.all(terms)) }
        return alternatives.isEmpty ? .all([]) : .any(alternatives)
    }
}

