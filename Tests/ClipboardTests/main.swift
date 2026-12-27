import Foundation

var failures = 0

func expect<T: Equatable>(_ label: String, _ actual: T, _ expected: T) {
    if actual == expected {
        print("ok    \(label)")
    } else {
        failures += 1
        print("FAIL  \(label): got \(actual), expected \(expected)")
    }
}

func text(_ string: String, source: String = "") -> ClipboardItem {
    ClipboardItem(content: .text(string), source: source)
}

expect("web address is a link", ClipboardItem.content(for: " https://example.com/a?b=c\n"), .link(URL(string: "https://example.com/a?b=c")!))
expect("address in a sentence is text", ClipboardItem.content(for: "see https://example.com"), .text("see https://example.com"))
expect("other schemes are text", ClipboardItem.content(for: "note:this"), .text("note:this"))
expect("text keeps its whitespace", ClipboardItem.content(for: "  indented\n"), .text("  indented\n"))
expect("blank is nothing", ClipboardItem.content(for: " \n\t"), nil)
expect("preview is one line", text("one\n  two\tthree").preview, "one two three")

var history = ClipboardHistory()
["a", "b", "c", "a"].forEach { history.add(text($0)) }
expect("newest first, listed once", history.items.map(\.preview), ["a", "c", "b"])

history.limit = 2
history.add(text("d"))
expect("oldest dropped past the limit", history.items.map(\.preview), ["d", "a"])

var heavy = ClipboardHistory()
heavy.byteLimit = 10
heavy.add(text("12345"))
heavy.add(text("67890"))
expect("fits exactly", heavy.items.count, 2)
heavy.add(text("x"))
expect("oldest dropped past the size", heavy.items.map(\.preview), ["x", "67890"])
heavy.add(text("far too long for it"))
expect("newest kept whatever its size", heavy.items.map(\.preview), ["far too long for it"])

var searched = ClipboardHistory()
searched.add(text("Café menu", source: "Safari"))
searched.add(text("shopping list", source: "Notes"))
expect("search ignores accents and case", searched.matching("CAFE").map(\.preview), ["Café menu"])
expect("search covers the app", searched.matching("notes list").map(\.preview), ["shopping list"])
expect("blank search shows all", searched.matching(" ").count, 2)

print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
