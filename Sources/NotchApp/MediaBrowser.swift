import Foundation

/// Anything the library can start, whichever list it came from.
struct LibraryEntry: Identifiable, Equatable {
    enum Source: Equatable {
        case favorite(SonosItem)
        case sonosPlaylist(SonosItem)
        case spotify(SpotifyPlayer.Playlist)
    }

    let source: Source

    var id: String {
        switch source {
        case .favorite(let item), .sonosPlaylist(let item): return item.id
        case .spotify(let playlist): return "spotify:playlist:\(playlist.id)"
        }
    }

    var title: String {
        switch source {
        case .favorite(let item), .sonosPlaylist(let item): return item.title
        case .spotify(let playlist): return playlist.name
        }
    }

    var subtitle: String {
        switch source {
        case .favorite(let item): return item.subtitle.isEmpty ? "My Sonos" : item.subtitle
        case .sonosPlaylist(let item): return item.subtitle.isEmpty ? "Sonos playlist" : item.subtitle
        case .spotify(let playlist):
            let owner = playlist.owner.isEmpty ? "Spotify" : playlist.owner
            // Spotify leaves the count out for some playlists; no count beats "0 songs".
            guard playlist.trackCount > 0 else { return owner }
            return "\(owner) · \(playlist.trackCount) \(playlist.trackCount == 1 ? "song" : "songs")"
        }
    }

    var artworkURL: String {
        switch source {
        case .favorite(let item), .sonosPlaylist(let item): return item.artworkURL
        case .spotify(let playlist): return playlist.imageURL
        }
    }

    var spotifyURL: URL? {
        guard case .spotify = source else { return nil }
        return URL(string: id)
    }
}

/// The library browser's state: what the household can play, which group to play it on, and
/// what is being started. Sonos favourites and playlists come from a speaker; Spotify playlists
/// from the connected account, started through the speakers' own Spotify login.
@MainActor
final class MediaBrowser: ObservableObject {
    @Published private(set) var favorites: [SonosItem] = []
    @Published private(set) var sonosPlaylists: [SonosItem] = []
    @Published private(set) var spotifyPlaylists: [SpotifyPlayer.Playlist] = []
    @Published private(set) var isLoading = false
    /// What the library is showing and what's typed in it. Kept here because the views go away
    /// whenever the pointer leaves the panel.
    @Published var page = Page.library
    @Published var query = ""
    /// Public playlists found on Spotify, and the search they answer.
    @Published private(set) var catalog: [SpotifyPlayer.Playlist] = []
    @Published private(set) var catalogQuery: String?
    @Published private(set) var isSearchingCatalog = false
    /// The last few things started from here, newest first.
    @Published private(set) var recentIDs = UserDefaults.standard.stringArray(forKey: MediaBrowser.recentKey) ?? []
    @Published private(set) var message: String?
    /// The item being started, for its spinner.
    @Published private(set) var startingID: String?
    /// Chosen in the browser's picker; otherwise the group that is showing, else the one last
    /// used here, else the first.
    @Published var targetGroupID: String? {
        didSet { if targetGroupID != oldValue, let targetGroup { sonos.remember(targetGroup) } }
    }

    enum Page {
        case library, rooms, create
    }

    private static let recentKey = "recentlyStartedIDs"
    private static let recentLimit = 8

    let sonos: SonosController
    let spotify: SpotifyAuth
    /// Prompt-to-tracks through the playlist service; its results play through `playGenerated`.
    let generator = PlaylistGenerator()
    private let player: SpotifyPlayer
    private let media: MediaController
    /// The Spotify app on this Mac, read and paused when its music moves to the speakers.
    private let local = LocalPlayerSource()
    private var loadTask: Task<Void, Never>?
    private var loadedAt: Date?
    private var catalogTask: Task<Void, Never>?

    init(sonos: SonosController, spotify: SpotifyAuth, media: MediaController) {
        self.sonos = sonos
        self.spotify = spotify
        self.player = SpotifyPlayer(auth: spotify)
        self.media = media
    }

    /// A chosen group that has since changed (regrouped in the Sonos app) is followed through
    /// the room it was chosen by, its coordinator then; with that room gone it is no group at
    /// all, never some other one, so nothing starts where it wasn't asked to.
    var targetGroup: SonosGroup? {
        if let targetGroupID {
            return sonos.groups.first { $0.id == targetGroupID }
                ?? sonos.groups.first { $0.members.contains { $0.uuid == targetGroupID } }
        }
        return sonos.activeGroup ?? sonos.lastUsedGroup ?? sonos.groups.first
    }

    // MARK: Finding

    /// Spotify playlists first: they are the list most likely to be long and looked through.
    var entries: [LibraryEntry] {
        spotifyPlaylists.map { LibraryEntry(source: .spotify($0)) }
            + favorites.map { LibraryEntry(source: .favorite($0)) }
            + sonosPlaylists.map { LibraryEntry(source: .sonosPlaylist($0)) }
    }

    func recent(in entries: [LibraryEntry]) -> [LibraryEntry] {
        recentIDs.compactMap { id in entries.first { $0.id == id } }
    }

    /// For starting something without opening the library: what was started lately, then My
    /// Sonos, then the newest Spotify playlists.
    var quickPicks: [LibraryEntry] {
        let entries = entries
        var seen: Set<String> = []
        return (recent(in: entries) + favorites.map { LibraryEntry(source: .favorite($0)) } + entries)
            .filter { seen.insert($0.id).inserted }
    }

    /// Looks through all of Spotify. Only ever on request, never as you type: every request
    /// counts toward the rate limit Now Playing depends on.
    func searchCatalog(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        catalogTask?.cancel()
        catalog = []
        catalogQuery = text
        isSearchingCatalog = true
        message = nil
        catalogTask = Task { [weak self] in
            guard let self else { return }
            do {
                let found = try await player.searchPlaylists(text)
                guard !Task.isCancelled else { return }
                catalog = found
            } catch {
                guard !Task.isCancelled else { return }
                catalogQuery = nil
                message = "Spotify: \(error.localizedDescription)"
            }
            isSearchingCatalog = false
        }
    }

    /// Lists are fetched when the browser opens and kept for five minutes; the refresh button
    /// forces it.
    func load(force: Bool = false) {
        guard loadTask == nil else { return }
        if !force, let loadedAt, Date().timeIntervalSince(loadedAt) < 300 { return }
        isLoading = true
        message = nil
        loadTask = Task { [weak self] in
            defer { self?.loadTask = nil }
            guard let self else { return }
            let spotifyConnected = spotify.isConnected
            async let favorites = attempt { try await self.sonos.favorites() }
            async let playlists = attempt { try await self.sonos.sonosPlaylists() }
            async let spotifyPlaylists = attempt { spotifyConnected ? try await self.player.playlists() : [] }
            var failures: [String] = []
            switch await favorites {
            case .success(let items): self.favorites = items
            case .failure(let error): failures.append("Favourites: \(error.localizedDescription)")
            }
            switch await playlists {
            case .success(let items): self.sonosPlaylists = items
            case .failure(let error): failures.append("Sonos playlists: \(error.localizedDescription)")
            }
            switch await spotifyPlaylists {
            case .success(let items): self.spotifyPlaylists = items
            case .failure(let error): failures.append("Spotify: \(error.localizedDescription)")
            }
            message = failures.isEmpty ? nil : failures.joined(separator: " ")
            loadedAt = Date()
            isLoading = false
        }
    }

    func play(_ entry: LibraryEntry, completion: @escaping (Bool) -> Void) {
        switch entry.source {
        case .favorite(let item), .sonosPlaylist(let item): play(item, completion: completion)
        case .spotify(let playlist): play(playlist, completion: completion)
        }
    }

    func play(_ item: SonosItem, completion: @escaping (Bool) -> Void) {
        start(id: item.id, completion: completion) { item }
    }

    func play(_ playlist: SpotifyPlayer.Playlist, completion: @escaping (Bool) -> Void) {
        start(id: "spotify:playlist:\(playlist.id)", completion: completion) { [sonos] in
            try await sonos.spotifyPlaylistItem(id: playlist.id, name: playlist.name, owner: playlist.owner, artworkURL: playlist.imageURL)
        }
    }

    /// Starts what the generator produced on the chosen group.
    func playGenerated(completion: @escaping (Bool) -> Void) {
        guard startingID == nil else { return }
        guard let group = targetGroup else {
            message = "No Sonos group to play on."
            completion(false)
            return
        }
        let tracks = generator.tracks
        let name = generator.name
        startingID = "generated"
        message = nil
        Task { [weak self] in
            guard let self else { return }
            var started = false
            do {
                try await sonos.play(tracks: tracks, named: name, on: group)
                started = true
            } catch {
                message = error.localizedDescription
                sonosLog.error("start generated on \(group.label, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
            startingID = nil
            if started { media.refreshSoon() }
            completion(started)
        }
    }

    /// Keeps what the generator produced as a private playlist in the Spotify account.
    func saveGenerated() {
        guard generator.phase == .complete, generator.saving != .saving, generator.saving != .saved,
              !generator.tracks.isEmpty else { return }
        let list = generator.listID
        guard spotify.isConnected else {
            generator.saveFinished(list: list, error: "Connect Spotify in Settings to save playlists.")
            return
        }
        let tracks = generator.tracks
        let prompt = generator.prompt
        let typed = generator.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = typed.isEmpty ? prompt : typed
        let existing = generator.savedPlaylist
        generator.saveStarted()
        Task { [weak self] in
            guard let self else { return }
            do {
                let playlist: SpotifyPlayer.Playlist
                if let existing {
                    playlist = existing
                } else {
                    playlist = try await player.createPlaylist(named: name, description: "Made in Notch from “\(prompt)”")
                    generator.saveCreated(playlist, list: list)
                }
                try await player.addTracks(tracks.map(\.id), to: playlist.id)
                generator.saveFinished(list: list)
                // Listed at once, under the first song's art until Spotify has made a cover.
                spotifyPlaylists.removeAll { $0.id == playlist.id }
                spotifyPlaylists.insert(
                    SpotifyPlayer.Playlist(id: playlist.id, name: playlist.name, owner: playlist.owner,
                                           imageURL: tracks.first?.artworkURL ?? "", trackCount: tracks.count),
                    at: 0
                )
                playlistLog.notice("saved \(tracks.count) tracks to Spotify")
            } catch {
                generator.saveFinished(list: list, error: error.localizedDescription)
                playlistLog.error("save failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Moves what the Spotify app on this Mac is playing to `group` as that track's Spotify
    /// radio, through the account linked in the Sonos app: the track again from the top, then
    /// similar music rather than silence once it ends. The Mac is paused first:
    /// Spotify streams one player per account, and a speaker started while the Mac is still
    /// streaming is stopped a few seconds in. If the speakers then fail, the Mac plays on.
    func moveFromMac(to group: SonosGroup?) {
        guard startingID == nil else { return }
        guard let group else {
            message = "No Sonos group to play on."
            return
        }
        startingID = "mac"
        message = nil
        Task { [weak self] in
            guard let self else { return }
            defer { startingID = nil }
            guard let track = await local.spotifyTrack() else {
                message = "Spotify on this Mac isn't on a track the speakers can play."
                return
            }
            let wasPlaying = media.isPlaying
            await local.pauseSpotify()
            do {
                try await sonos.play(sonos.spotifyTrackRadioItem(track), on: group)
                sonosLog.notice("moved \(track.name, privacy: .public) from this Mac to \(group.label, privacy: .public)")
                media.refreshSoon()
            } catch {
                if wasPlaying { local.control("play", app: "Spotify") }
                message = error.localizedDescription
                sonosLog.error("move to \(group.label, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func start(id: String, completion: @escaping (Bool) -> Void, resolve: @escaping @MainActor () async throws -> SonosItem) {
        guard startingID == nil else { return }
        guard let group = targetGroup else {
            message = "No Sonos group to play on."
            completion(false)
            return
        }
        startingID = id
        message = nil
        Task { [weak self] in
            guard let self else { return }
            var started = false
            do {
                let item = try await resolve()
                try await sonos.play(item, on: group)
                started = true
                recentIDs = Array(([id] + recentIDs.filter { $0 != id }).prefix(Self.recentLimit))
                UserDefaults.standard.set(recentIDs, forKey: Self.recentKey)
            } catch {
                message = error.localizedDescription
                sonosLog.error("start on \(group.label, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
            startingID = nil
            if started { media.refreshSoon() }
            completion(started)
        }
    }

    private func attempt<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await operation()) } catch { return .failure(error) }
    }
}
