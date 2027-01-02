import AppKit
import Combine
import OSLog

/// Reads and controls "Now Playing" from every enabled source and shows the one that is actually
/// playing: the Spotify account (any Spotify Connect device), Sonos speakers on the LAN (music
/// started from the Sonos app), and the Spotify or Music app on this Mac. With nothing playing
/// anywhere, a paused source is shown; with none of those, nothing. Controls go to the shown one.
@MainActor
final class MediaController: ObservableObject {
    @Published var title: String = ""
    @Published var artist: String = ""
    @Published var isPlaying: Bool = false
    @Published var hasTrack: Bool = false
    @Published var activeApp: String = ""
    @Published var artwork: NSImage?
    /// Set while the shown track is the last one heard from a speaker that has stopped answering.
    @Published private(set) var unresponsiveSpeaker: String?
    /// Why the last control pressed did nothing. Goes away once it has been on show for a while.
    @Published private(set) var commandError: String?
    /// Elapsed seconds into the current track, interpolated between polls so the bar moves smoothly.
    @Published var position: Double = 0
    @Published var duration: Double = 0

    private let spotify: SpotifyAuth
    private let spotifyPlayer: SpotifyPlayer
    private let sonos: SonosController
    private let local = LocalPlayerSource()
    private var subscriptions: Set<AnyCancellable> = []

    private var timer: Timer?
    private var ticker: Timer?
    private var poll: Task<Void, Never>?
    private var lastArtworkURL: String?
    /// Position last read from the player, and when it was read — the tick extrapolates from this.
    private var baseline: (position: Double, at: Date)?
    /// Ignore polled positions briefly after a seek, until the player catches up.
    private var seekGuardUntil: Date?
    /// Same for play/pause: remote players report the old state for a beat after a command.
    private var playGuardUntil: Date?
    /// Which source the notch is showing, so controls reach the right player and the view can
    /// offer source-specific extras (Sonos grouping).
    @Published private(set) var activeSource: MediaSourceKind?
    /// The Spotify app on this Mac is what's showing, so its music can be moved to the speakers.
    var isMacSpotify: Bool { activeSource == .local && activeApp == "Spotify" }
    private var commandErrorAt = Date.distantPast
    private var commandErrorDismissal: Task<Void, Never>?
    /// Counts controls pressed, so one that fails late can't speak over a newer one.
    private var commandCount = 0
    private var spotifyFailures = 0
    /// The account's player is read at most this often: every 5s with the notch open, every 30s
    /// closed, where only the playing indicator needs it. Every 2s around the clock was ~43,000
    /// calls a day and got the app rate-limited for hours. A command or the notch opening
    /// clears the wait so the result shows at once.
    private var spotifyPollInterval: TimeInterval { isVisible ? 5 : 30 }
    private var nextSpotifyPoll = Date.distantPast
    /// Each read of the Mac's players starts an osascript, so they aren't read on every 2s tick:
    /// only when Spotify or Music announces a change (play, pause, skip, new track), after a
    /// command, and otherwise every 5s open / 30s closed to correct the position the ticker
    /// extrapolates. With neither app running nothing is started at all.
    private var localPollInterval: TimeInterval { isVisible ? 5 : 30 }
    private var nextLocalPoll = Date.distantPast
    private var lastLocalSnapshot: MediaSnapshot?
    private static let localPlayerNotifications = [
        Notification.Name("com.spotify.client.PlaybackStateChanged"),
        Notification.Name("com.apple.Music.playerInfo"),
    ]

    /// Whether the notch is open; set by the app delegate.
    var isVisible = false {
        didSet {
            guard isVisible, !oldValue else { return }
            // A failure that came in while the notch was shut still shows, unless it is old news.
            if commandError != nil {
                if Date().timeIntervalSince(commandErrorAt) > 60 { commandError = nil } else { dismissCommandErrorLater() }
            }
            nextSpotifyPoll = .distantPast
            nextLocalPoll = .distantPast
            refresh()
        }
    }
    private var lastSpotifySnapshot: MediaSnapshot?
    private var lastNote = ""

    init(spotify: SpotifyAuth, sonos: SonosController) {
        self.spotify = spotify
        self.spotifyPlayer = SpotifyPlayer(auth: spotify)
        self.sonos = sonos
        // A source switching on or off mid-track shouldn't leave its state on screen until the
        // next poll; drop it and read fresh.
        spotify.$isConnected.dropFirst().removeDuplicates()
            .merge(with: sonos.$isEnabled.dropFirst().removeDuplicates())
            .sink { [weak self] _ in
                self?.lastSpotifySnapshot = nil
                self?.clear()
                self?.refresh()
            }
            .store(in: &subscriptions)
        let center = DistributedNotificationCenter.default()
        for name in Self.localPlayerNotifications {
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.nextLocalPoll = .distantPast
                    self?.refresh()
                }
                .store(in: &subscriptions)
        }
    }

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard isPlaying, duration > 0, let baseline else { return }
        position = min(baseline.position + Date().timeIntervalSince(baseline.at), duration)
    }

    // MARK: Reading

    private func refresh() {
        // A slow source shouldn't stack polls behind it.
        guard poll == nil else { return }
        poll = Task { [weak self] in
            defer { self?.poll = nil }
            guard let self else { return }
            async let fromSonos: (group: SonosGroup, snapshot: MediaSnapshot)? = sonos.isEnabled ? sonos.snapshot() : nil
            async let fromLocal: MediaSnapshot? = localSnapshot()
            let sonosReading = await fromSonos
            let localReading = await fromLocal
            // The speakers and the Mac are read on the LAN for free; the account is only needed
            // for what they can't see (a Connect session, a phone), so it isn't asked while
            // either of them is playing.
            let playingNearby = sonosReading?.snapshot.isLive == true || localReading?.isLive == true
            let fromSpotify: MediaSnapshot? = spotify.isConnected && !playingNearby ? await spotifySnapshot() : nil
            guard let (kind, snapshot) = MediaSelection.choose(spotify: fromSpotify, sonos: sonosReading?.snapshot, local: localReading) else {
                note("nothing playing on any source")
                activeSource = nil
                clear()
                await sonos.show(nil)
                return
            }
            note("\(snapshot.isPlaying ? "playing" : "paused") via \(snapshot.label): \(snapshot.title)\(snapshot.unresponsiveSpeaker.map { " (\($0) not responding)" } ?? "")")
            activeSource = kind
            apply(snapshot)
            // The speakers panel follows what's showing: the Sonos group itself, or the group a
            // Spotify Connect session is on, so its rooms can be changed from here as well.
            switch kind {
            case .sonos: await sonos.show(sonosReading?.group)
            case .spotifyAPI: await sonos.show(sonos.group(forDevice: snapshot.device))
            case .local: await sonos.show(nil)
            }
        }
    }

    /// The Mac's players, read only when something may have changed (see `localPollInterval`).
    /// In between, the last reading is reused without its position, so the ticker keeps
    /// extrapolating instead of jumping back to the old value.
    private func localSnapshot() async -> MediaSnapshot? {
        let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        guard running.contains("com.spotify.client") || running.contains("com.apple.Music") else {
            lastLocalSnapshot = nil
            return nil
        }
        guard Date() >= nextLocalPoll else {
            guard var cached = lastLocalSnapshot else { return nil }
            cached.position = nil
            return cached
        }
        nextLocalPoll = Date().addingTimeInterval(localPollInterval)
        let snapshot = await local.snapshot()
        lastLocalSnapshot = snapshot
        return snapshot
    }

    /// The Spotify API's view, holding the last good reading through a few transient failures
    /// (offline, rate-limited, token mid-refresh) rather than flashing "Nothing playing".
    private func spotifySnapshot() async -> MediaSnapshot? {
        guard Date() >= nextSpotifyPoll else { return lastSpotifySnapshot }
        nextSpotifyPoll = Date().addingTimeInterval(spotifyPollInterval)
        do {
            guard let state = try await spotifyPlayer.state() else {
                spotifyFailures = 0
                lastSpotifySnapshot = nil
                return nil
            }
            spotifyFailures = 0
            let snapshot = MediaSnapshot(
                title: state.title,
                artist: state.artist,
                isPlaying: state.isPlaying,
                artworkURL: state.artworkURL,
                position: state.position,
                duration: state.duration,
                label: state.device.isEmpty ? "Spotify" : "Spotify · \(state.device)",
                device: state.device
            )
            lastSpotifySnapshot = snapshot
            return snapshot
        } catch {
            spotifyFailures += 1
            // A rate limit is logged once, with its length, where it is set.
            if case SpotifyError.rateLimited = error {} else {
                note("Spotify poll failed: \(error.localizedDescription)")
            }
            if spotifyFailures >= 3 || !spotify.isConnected { lastSpotifySnapshot = nil }
            return lastSpotifySnapshot
        }
    }

    /// Logs each change in what is shown, so the unified log (subsystem com.robin.notch)
    /// explains a "Nothing playing" without a debugger attached.
    private func note(_ line: String) {
        guard line != lastNote else { return }
        lastNote = line
        spotifyLog.notice("\(line, privacy: .public)")
    }

    private func clear() {
        hasTrack = false
        isPlaying = false
        activeApp = ""
        unresponsiveSpeaker = nil
        artwork = nil
        lastArtworkURL = nil
        position = 0
        duration = 0
        baseline = nil
    }

    private func apply(_ snapshot: MediaSnapshot) {
        activeApp = snapshot.label
        unresponsiveSpeaker = snapshot.unresponsiveSpeaker
        title = snapshot.title
        artist = snapshot.artist
        if let guardUntil = playGuardUntil, Date() < guardUntil {
            // Keep the optimistic value until the player has caught up.
        } else {
            playGuardUntil = nil
            isPlaying = snapshot.isPlaying
        }
        hasTrack = true
        loadArtwork(urlString: snapshot.artworkURL)
        applyTiming(position: snapshot.position, duration: snapshot.duration)
    }

    private func applyTiming(position: Double?, duration: Double) {
        self.duration = max(duration, 0)
        // A just-issued seek hasn't necessarily landed in the player yet; keep our own value.
        if let guardUntil = seekGuardUntil, Date() < guardUntil { return }
        seekGuardUntil = nil
        guard let position, self.duration > 0 else {
            if self.duration <= 0 { baseline = nil; self.position = 0 }
            return
        }
        let clamped = min(max(position, 0), self.duration)
        baseline = (clamped, Date())
        self.position = clamped
    }

    private func loadArtwork(urlString: String) {
        guard !urlString.isEmpty, urlString.hasPrefix("http") else {
            if !urlString.hasPrefix("http") { artwork = nil }
            return
        }
        guard urlString != lastArtworkURL else { return }
        lastArtworkURL = urlString
        guard let url = URL(string: urlString) else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data, let image = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.artwork = image }
            }
        }.resume()
    }

    // MARK: Controls

    func playPause() {
        let wasPlaying = isPlaying
        switch activeSource {
        case .spotifyAPI:
            optimisticToggle(wasPlaying)
            remoteCommand(wasPlaying ? .pause : .play) { [spotifyPlayer] in
                if wasPlaying { try await spotifyPlayer.pause() } else { try await spotifyPlayer.play() }
            }
        case .sonos:
            optimisticToggle(wasPlaying)
            remoteCommand(wasPlaying ? .pause : .play) { [sonos] in
                if wasPlaying { try await sonos.pause() } else { try await sonos.play() }
            }
        case .local, nil:
            localCommand("playpause")
        }
    }

    func next() {
        switch activeSource {
        case .spotifyAPI: remoteCommand(.next) { [spotifyPlayer] in try await spotifyPlayer.next() }
        case .sonos: remoteCommand(.next) { [sonos] in try await sonos.next() }
        case .local, nil: localCommand("next track")
        }
    }

    func previous() {
        switch activeSource {
        case .spotifyAPI: remoteCommand(.previous) { [spotifyPlayer] in try await spotifyPlayer.previous() }
        case .sonos: remoteCommand(.previous) { [sonos] in try await sonos.previous() }
        case .local, nil: localCommand("previous track")
        }
    }

    /// Scrub to `seconds`. Optimistically moves the bar so dragging feels immediate.
    func seek(to seconds: Double) {
        guard duration > 0 else { return }
        let target = min(max(seconds, 0), duration)
        position = target
        baseline = (target, Date())
        seekGuardUntil = Date().addingTimeInterval(1.5)
        switch activeSource {
        case .spotifyAPI: remoteCommand(.seek) { [spotifyPlayer] in try await spotifyPlayer.seek(to: target) }
        case .sonos: remoteCommand(.seek) { [sonos] in try await sonos.seek(to: target) }
        case .local, nil:
            local.seek(to: target, app: localApp)
            nextLocalPoll = Date().addingTimeInterval(1.5)
        }
    }

    /// Plays the Sonos queue from its `index`th item (1-based).
    func jump(to index: Int) {
        remoteCommand(.jump) { [sonos] in try await sonos.jump(to: index) }
    }

    /// Flip the button immediately so it doesn't lag the click by a network round trip.
    private func optimisticToggle(_ wasPlaying: Bool) {
        isPlaying = !wasPlaying
        playGuardUntil = Date().addingTimeInterval(1.5)
        if !wasPlaying { baseline = (position, Date()) }
    }

    /// Re-reads every source once something started outside the controller (the browser
    /// starting a Sonos group) has had a moment to show up.
    func refreshSoon() {
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            self?.refresh()
        }
    }

    /// Runs a network command, then re-reads once the player has had a moment to apply it.
    private func remoteCommand(_ command: PlayerCommand, _ operation: @escaping @MainActor () async throws -> Void) {
        commandCount += 1
        let number = commandCount
        commandErrorDismissal?.cancel()
        commandError = nil
        // Named now: by the time a command times out, something else may be showing.
        let player = activeSource == .sonos ? sonos.activeGroup?.name ?? "Sonos" : "Spotify"
        Task { [weak self] in
            guard let self else { return }
            nextSpotifyPoll = .distantPast
            do {
                try await operation()
            } catch {
                spotifyLog.error("\(command.rawValue, privacy: .public) on \(player, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                if number == commandCount {
                    // The button goes back to what the player is really doing.
                    playGuardUntil = nil
                    commandError = command.failureMessage(player: player, error: error)
                    commandErrorAt = Date()
                    if isVisible { dismissCommandErrorLater() }
                }
                if case SpotifyError.premiumRequired = error {
                    spotify.lastError = error.localizedDescription
                }
            }
            try? await Task.sleep(for: .milliseconds(600))
            refresh()
        }
    }

    private func dismissCommandErrorLater() {
        commandErrorDismissal?.cancel()
        commandErrorDismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.commandError = nil
        }
    }

    private func localCommand(_ command: String) {
        local.control(command, app: localApp)
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.nextLocalPoll = .distantPast
            self?.refresh()
        }
    }

    /// The scripted player's name while it is the one showing; otherwise let the source pick.
    private var localApp: String? {
        activeSource == .local && !activeApp.isEmpty ? activeApp : nil
    }
}
