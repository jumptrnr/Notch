import Foundation

var failures = 0

func expect(_ label: String, _ actual: [String], _ expected: [String]) {
    if actual == expected {
        print("ok    \(label)")
    } else {
        failures += 1
        print("FAIL  \(label): got \(actual), expected \(expected)")
    }
}

let library: [(title: String, owner: String)] = [
    ("Summer Jazz", "Robin"),
    ("Jazz", "Spotify"),
    ("Late Night", "Jazz FM"),
    ("Jazz for Sleep", "Spotify"),
    ("Beyoncé Essentials", "Apple"),
    ("Acidjazz mix", "Robin"),
    ("Run / 180bpm", "Robin"),
]

func search(_ query: String) -> [String] {
    LibrarySearch.rank(library, query: query, title: \.title, detail: \.owner).map(\.title)
}

expect("closest title first", search("jazz"), ["Jazz", "Jazz for Sleep", "Summer Jazz", "Acidjazz mix", "Late Night"])
expect("any word order", search("jazz summer"), ["Summer Jazz"])
expect("title and owner together", search("jazz spotify"), ["Jazz", "Jazz for Sleep"])
expect("accents don't matter", search("beyonce"), ["Beyoncé Essentials"])
expect("words after punctuation", search("180"), ["Run / 180bpm"])
expect("no match", search("polka"), [])
expect("blank keeps the order", search("  "), library.map(\.title))

print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
exit(failures == 0 ? 0 : 1)
