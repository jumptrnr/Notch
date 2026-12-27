import Foundation

/// Matching for the library's search field. Every word typed has to appear somewhere in the
/// title or the detail line, in any order and without regard to case or accents, and the closest
/// titles come first, so the top result is the one Return should play.
enum LibrarySearch {
    static func rank<Item>(_ items: [Item], query: String, title: (Item) -> String, detail: (Item) -> String) -> [Item] {
        let needle = fold(query)
        guard !needle.isEmpty else { return items }
        return items.enumerated()
            .compactMap { offset, item in
                score(needle, title: fold(title(item)), detail: fold(detail(item))).map { (score: $0, offset: offset, item: item) }
            }
            // The library's own order breaks ties; `sorted` alone doesn't promise to keep it.
            .sorted { ($0.score, $0.offset) < ($1.score, $1.offset) }
            .map(\.item)
    }

    /// Lower is closer; nil is no match. Expects folded text.
    private static func score(_ needle: String, title: String, detail: String) -> Int? {
        if title == needle { return 0 }
        if title.hasPrefix(needle) { return 1 }
        let words = needle.split(separator: " ")
        let titleWords = title.split { !$0.isLetter && !$0.isNumber }
        if words.allSatisfy({ word in titleWords.contains { $0.hasPrefix(word) } }) { return 2 }
        if words.allSatisfy({ title.contains($0) }) { return 3 }
        if words.allSatisfy({ title.contains($0) || detail.contains($0) }) { return 4 }
        return nil
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
