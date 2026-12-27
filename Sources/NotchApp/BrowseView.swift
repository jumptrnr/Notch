import SwiftUI

/// The library in the Now Playing tab: search, filters and a list to pick from, with making a
/// playlist and choosing rooms as pages of their own. Picking something starts it on the chosen
/// group.
struct BrowseView: View {
    @ObservedObject var browser: MediaBrowser
    @ObservedObject var sonos: SonosController
    @ObservedObject var generator: PlaylistGenerator
    @ObservedObject var media: MediaController
    let close: () -> Void
    let openQueue: () -> Void

    @AppStorage("libraryFilter") private var filter = Filter.all
    @AppStorage("librarySortedByName") private var sortedByName = false
    @AppStorage("playlistSongCount") private var songCount = PlaylistGenerator.songCount
    /// The result Return plays, moved with the arrow keys.
    @State private var selection = 0

    enum Filter: String, CaseIterable {
        case all = "All"
        case spotify = "Spotify"
        case favorites = "My Sonos"
        case playlists = "Sonos playlists"

        func includes(_ entry: LibraryEntry) -> Bool {
            switch entry.source {
            case .spotify: return self == .all || self == .spotify
            case .favorite: return self == .all || self == .favorites
            case .sonosPlaylist: return self == .all || self == .playlists
            }
        }
    }

    /// Spotify only earns a chip once the account's playlists are listed.
    private var filters: [Filter] {
        browser.spotifyPlaylists.isEmpty ? [.all, .favorites, .playlists] : Filter.allCases
    }

    private var activeFilter: Filter { filters.contains(filter) ? filter : .all }

    private var needle: String { browser.query.trimmingCharacters(in: .whitespaces) }

    /// The library under the current filter, in the chosen order.
    private var listed: [LibraryEntry] {
        let entries = browser.entries.filter(activeFilter.includes)
        guard sortedByName else { return entries }
        return entries.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var matches: [LibraryEntry] {
        LibrarySearch.rank(listed, query: needle, title: \.title, detail: \.subtitle)
    }

    /// Public playlists for the words in the field now, without the ones already matched above.
    private func catalogMatches(besides matches: [LibraryEntry]) -> [LibraryEntry] {
        guard browser.catalogQuery == needle else { return [] }
        let known = Set(matches.map(\.id))
        return browser.catalog.map { LibraryEntry(source: .spotify($0)) }.filter { !known.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 7) {
            header
            switch browser.page {
            case .rooms: rooms
            case .create: CreatePlaylistView(generator: generator, browser: browser, media: media, openQueue: openQueue)
            case .library: library
            }
            if let message = browser.message {
                Text(message)
                    .font(.ui(9))
                    .foregroundStyle(.red.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onChange(of: browser.query) { _, _ in selection = 0 }
        .onChange(of: filter) { _, _ in selection = 0 }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 7) {
            PanelIconButton(symbol: "chevron.left", help: browser.page == .library ? "Back" : "Back to the library") {
                if browser.page == .library { close() } else { browser.page = .library }
            }
            if browser.page == .create {
                Text(generator.phase == .complete ? "Your playlist" : "New playlist")
                    .font(.ui(12, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
            } else {
                SearchField(prompt: "Search playlists", text: $browser.query, onSubmit: submit)
                    .frame(minWidth: 130)
                    // Typing means looking for music, whichever page is out.
                    .onChange(of: browser.query) { _, _ in browser.page = .library }
                Button {
                    browser.page = .create
                } label: {
                    Chip(icon: "wand.and.stars", text: createLabel)
                }
                .buttonStyle(.plain)
                .help(generator.phase == .complete ? "The playlist you made" : "Make a playlist from a description")
            }
            Button {
                browser.page = browser.page == .rooms ? .library : .rooms
            } label: {
                Chip(icon: "hifispeaker.fill", text: browser.targetGroup?.label ?? "No speakers",
                     chevron: browser.page == .rooms ? "chevron.up" : "chevron.down", filled: browser.page == .rooms)
            }
            .buttonStyle(.plain)
            .help(browser.page == .rooms ? "Back to the library" : "Choose the rooms to play on")
        }
        .frame(height: 22)
    }

    private var createLabel: String {
        switch generator.phase {
        case .idle, .failed: return "Create"
        case .generating: return "Making…"
        case .complete: return "Made"
        }
    }

    /// Which rooms the next thing starts on: the chosen group's rooms ticked, the rest a tick
    /// away, and the name of any room elsewhere a way to start there instead.
    private var rooms: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("PLAY ON")
                    .font(.ui(8, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.white.opacity(0.5))
                Text("Tick the rooms that should play together")
                    .font(.ui(9))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if media.isMacSpotify {
                    // Picking rooms doesn't move music already playing on the Mac; this does.
                    Button {
                        browser.moveFromMac(to: browser.targetGroup)
                    } label: {
                        Chip(icon: browser.startingID == "mac" ? "hourglass" : "laptopcomputer",
                             text: "Move \(media.title.isEmpty ? "Spotify" : media.title) here")
                            .frame(maxWidth: 180)
                    }
                    .buttonStyle(.plain)
                    .disabled(browser.startingID != nil || browser.targetGroup == nil)
                    .help("Play what Spotify on this Mac is playing on these rooms, and pause the Mac")
                }
                Button {
                    browser.page = .library
                } label: {
                    Chip(icon: "checkmark", text: "Done", filled: true)
                }
                .buttonStyle(.plain)
            }
            .frame(height: 18)
            ScrollView(.vertical) {
                RoomList(sonos: sonos, group: browser.targetGroup,
                         select: { browser.targetGroupID = $0.id },
                         regrouped: { browser.targetGroupID = $0 })
                    .padding(.trailing, 2)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Library

    @ViewBuilder
    private var library: some View {
        chips
        if !needle.isEmpty {
            actions
        }
        if browser.entries.isEmpty, needle.isEmpty {
            placeholder(browser.isLoading ? "Reading your library…" : "Nothing here yet. Star things in the Sonos app, or connect Spotify in Settings.")
        } else if needle.isEmpty {
            shelves
        } else {
            results
        }
    }

    private var chips: some View {
        HStack(spacing: 2) {
            ForEach(filters, id: \.self) { candidate in
                FilterChip(text: candidate.rawValue, selected: candidate == activeFilter) { filter = candidate }
            }
            Spacer(minLength: 0)
            Button {
                sortedByName.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.ui(8, weight: .semibold))
                    Text(sortedByName ? "A–Z" : "Library order")
                        .font(.ui(9, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.6))
                .frame(height: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(sortedByName ? "Sort in the library's own order" : "Sort by name")
            if browser.isLoading {
                ProgressView().controlSize(.mini).frame(width: 20, height: 20)
            } else {
                PanelIconButton(symbol: "arrow.clockwise", help: "Reload") { browser.load(force: true) }
            }
        }
        .frame(height: 20)
    }

    /// What else the words in the field can do, whether or not they match something.
    private var actions: some View {
        HStack(spacing: 6) {
            actionButton("wand.and.stars", "Make a playlist", hint: "⌘↩", action: make)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(PlaylistGenerator.usable(needle) == nil)
                .help("Make a playlist from “\(needle)”")
            if browser.spotify.isConnected {
                actionButton("magnifyingglass", "Search all of Spotify", hint: nil) { browser.searchCatalog(needle) }
                    .disabled(browser.isSearchingCatalog || browser.catalogQuery == needle)
                    .help("Find public playlists matching “\(needle)”")
            }
        }
    }

    private func actionButton(_ symbol: String, _ text: String, hint: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.ui(9, weight: .semibold))
                Text(text)
                    .font(.ui(10, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let hint {
                    Text(hint)
                        .font(.ui(9, weight: .medium))
                        .opacity(0.5)
                }
            }
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Browsing: what was played lately, then everything, two to a line.
    private var shelves: some View {
        let listed = listed
        let recent = Array(browser.recent(in: listed).prefix(4))
        return ScrollView(.vertical) {
            VStack(spacing: 5) {
                if !recent.isEmpty {
                    SectionTitle(text: "Played lately")
                    grid(recent)
                        .padding(.bottom, 5)
                }
                if listed.isEmpty {
                    placeholder("Nothing in \(activeFilter.rawValue)")
                        .padding(.top, 20)
                } else {
                    SectionTitle(text: "\(activeFilter == .all ? "Everything" : activeFilter.rawValue) · \(listed.count)")
                    grid(listed)
                }
            }
            .padding(.bottom, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func grid(_ entries: [LibraryEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 5), GridItem(.flexible(), spacing: 5)], spacing: 5) {
            ForEach(entries) { row($0) }
        }
    }

    /// Searching: one to a line, best match first and ready for Return.
    private var results: some View {
        let matches = matches
        let found = catalogMatches(besides: matches)
        let all = matches + found
        let selectedID = all.indices.contains(selection) ? all[selection].id : nil
        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 3) {
                    if matches.isEmpty {
                        Text("Nothing in your library matches “\(needle)”")
                            .font(.ui(10))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                            .padding(.vertical, 6)
                    }
                    ForEach(matches) { entry in
                        row(entry, selected: entry.id == selectedID).id(entry.id)
                    }
                    if browser.catalogQuery == needle {
                        SectionTitle(text: browser.isSearchingCatalog ? "Searching Spotify…"
                                     : found.isEmpty ? "Nothing more on Spotify" : "On Spotify")
                            .padding(.top, 5)
                        ForEach(found) { entry in
                            row(entry, selected: entry.id == selectedID).id(entry.id)
                        }
                    }
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)
            .background(ArrowKeys { step in
                guard !all.isEmpty else { return false }
                selection = min(max(selection + step, 0), all.count - 1)
                proxy.scrollTo(all[selection].id)
                return true
            })
        }
    }

    private func row(_ entry: LibraryEntry, selected: Bool = false) -> some View {
        LibraryRow(entry: entry, selected: selected, starting: browser.startingID == entry.id,
                   disabled: browser.startingID != nil) { play(entry) }
    }

    // MARK: Actions

    /// Return plays the picked result; with nothing found, it makes a playlist instead.
    private func submit() {
        guard !needle.isEmpty else { return }
        let matches = matches
        let all = matches + catalogMatches(besides: matches)
        if all.indices.contains(selection) {
            play(all[selection])
        } else {
            make()
        }
    }

    private func play(_ entry: LibraryEntry) {
        browser.play(entry) { started in
            guard started else { return }
            browser.query = ""
            close()
        }
    }

    private func make() {
        guard PlaylistGenerator.usable(needle) != nil else { return }
        generator.generate(needle, songCount: songCount)
        browser.page = .create
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.ui(11))
            .foregroundStyle(.white.opacity(0.5))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
