import Foundation

/// One thing that was copied.
struct ClipboardItem: Identifiable, Equatable {
    enum Content: Equatable {
        case text(String)
        case link(URL)
        case files([URL])
        /// The image as it was on the pasteboard, and the pasteboard type it was under.
        case image(Data, type: String)
    }

    let id: UUID
    var content: Content
    /// Formatted versions of a text (RTF, HTML) by pasteboard type, so copying it again keeps
    /// its styling.
    var formatted: [String: Data]
    /// The app that was in front when it was copied.
    var source: String
    var copiedAt: Date

    init(id: UUID = UUID(), content: Content, formatted: [String: Data] = [:], source: String = "", copiedAt: Date = Date()) {
        self.id = id
        self.content = content
        self.formatted = formatted
        self.source = source
        self.copiedAt = copiedAt
    }

    /// A copied string, as a link when it is nothing but a web address. Blank text is nothing.
    static func content(for string: String) -> Content? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil {
            return .link(url)
        }
        return .text(string)
    }

    /// Everything a search should look through.
    var searchText: String {
        switch content {
        case .text(let text): return text
        case .link(let url): return url.absoluteString
        case .files(let urls): return urls.map(\.lastPathComponent).joined(separator: " ")
        case .image: return "image"
        }
    }

    /// What a row shows: the start of the text on as few lines as it takes.
    var preview: String {
        switch content {
        case .text(let text):
            return text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        case .link(let url): return url.absoluteString
        case .files(let urls): return urls.map(\.lastPathComponent).joined(separator: ", ")
        case .image: return "Image"
        }
    }

    var byteCount: Int {
        let body: Int
        switch content {
        case .text(let text): body = text.utf8.count
        case .image(let data, _): body = data.count
        case .link, .files: body = 0
        }
        return formatted.values.reduce(body) { $0 + $1.count }
    }
}

/// What has been copied, newest first, with each thing listed once. Bounded by count and by
/// size, because a handful of screenshots weighs more than a day of text.
struct ClipboardHistory {
    private(set) var items: [ClipboardItem] = []
    var limit = 60
    var byteLimit = 80_000_000

    /// Copying something already listed moves it to the top rather than listing it twice.
    mutating func add(_ item: ClipboardItem) {
        items.removeAll { $0.content == item.content }
        items.insert(item, at: 0)
        if items.count > limit { items.removeLast(items.count - limit) }
        var total = 0
        // The newest is always kept, whatever it weighs.
        let kept = items.prefix { total += $0.byteCount; return total <= byteLimit }.count
        items.removeLast(items.count - max(kept, 1))
    }

    mutating func remove(_ id: ClipboardItem.ID) {
        items.removeAll { $0.id == id }
    }

    mutating func clear() {
        items.removeAll()
    }

    func matching(_ query: String) -> [ClipboardItem] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return items }
        return items.filter { item in
            words.allSatisfy { word in
                [item.searchText, item.source].contains {
                    $0.range(of: word, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                }
            }
        }
    }
}
