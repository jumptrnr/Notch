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

// MARK: Which source is shown

func snapshot(_ title: String, playing: Bool, silent: String? = nil) -> MediaSnapshot {
    MediaSnapshot(title: title, artist: "", isPlaying: playing, artworkURL: "", position: nil, duration: 100, label: title, unresponsiveSpeaker: silent)
}

func chosen(spotify: MediaSnapshot? = nil, sonos: MediaSnapshot? = nil, local: MediaSnapshot? = nil) -> MediaSourceKind? {
    MediaSelection.choose(spotify: spotify, sonos: sonos, local: local)?.kind
}

let held = snapshot("Held", playing: true, silent: "Den")
expect("nothing anywhere", chosen(), nil)
expect("this Mac playing beats a silent speaker", chosen(sonos: held, local: snapshot("Mac", playing: true)), .local)
expect("the account playing beats a silent speaker", chosen(spotify: snapshot("Phone", playing: true), sonos: held), .spotifyAPI)
expect("a silent speaker beats paused players", chosen(spotify: snapshot("Phone", playing: false), sonos: held, local: snapshot("Mac", playing: false)), .sonos)
expect("same song on both is the speakers'", chosen(spotify: snapshot("Song", playing: true), sonos: snapshot("Song", playing: true)), .sonos)

// MARK: What a failed control says

expect("timeout names the speaker", PlayerCommand.next.failureMessage(player: "Den", error: URLError(.timedOut)), "Couldn't skip: Den didn't respond")
expect("other errors give their reason", PlayerCommand.pause.failureMessage(player: "Spotify", error: SpotifyError.message("No active Spotify device.")), "Couldn't pause: No active Spotify device.")

// MARK: Stand-in speakers

/// Two rooms, each its own group. Addresses listed in `silent` time out at once.
final class FakeSpeakers: URLProtocol {
    nonisolated(unsafe) static var silent: Set<String> = []
    nonisolated(unsafe) static var states = ["10.0.0.1": "PLAYING", "10.0.0.2": "STOPPED"]

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    static func escape(_ xml: String) -> String {
        xml.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    override func startLoading() {
        let ip = request.url!.host!
        guard !Self.silent.contains(ip) else {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let action = request.value(forHTTPHeaderField: "SOAPACTION") ?? ""
        let body: String
        if action.contains("GetZoneGroupState") {
            func group(_ id: String, _ ip: String, _ name: String) -> String {
                "<ZoneGroup Coordinator=\"\(id)\" ID=\"\(id)\"><ZoneGroupMember UUID=\"\(id)\" Location=\"http://\(ip):1400/d.xml\" ZoneName=\"\(name)\"/></ZoneGroup>"
            }
            body = "<ZoneGroupState>\(Self.escape(group("A", "10.0.0.1", "Den") + group("B", "10.0.0.2", "Kitchen")))</ZoneGroupState>"
        } else if action.contains("GetTransportInfo") {
            body = "<CurrentTransportState>\(Self.states[ip]!)</CurrentTransportState>"
        } else {
            let metadata = Self.escape("<item><dc:title>Song at \(ip)</dc:title><dc:creator>Artist</dc:creator></item>")
            body = "<TrackURI>x-file:a</TrackURI><TrackMetaData>\(metadata)</TrackMetaData><RelTime>0:00:10</RelTime><TrackDuration>0:03:00</TrackDuration>"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
func speakerTests() async {
    let domain = ProcessInfo.processInfo.processName
    UserDefaults.standard.removePersistentDomain(forName: domain)
    defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
    // The topology comes from the Kitchen, so it stays fresh while the Den is silent.
    UserDefaults.standard.set("10.0.0.2", forKey: "sonosKnownSpeaker")
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FakeSpeakers.self]
    var clock = Date()
    let sonos = SonosController(configuration: config, discover: { [] }, now: { clock })

    func poll() async -> MediaSnapshot? {
        let reading = await sonos.snapshot()
        await sonos.show(reading?.group)
        return reading?.snapshot
    }

    _ = await poll()
    expect("playing speaker shown", await poll()?.title, "Song at 10.0.0.1")

    FakeSpeakers.silent = ["10.0.0.1"]
    var warnings: [String?] = []
    for _ in 0..<5 { warnings.append(await poll()?.unresponsiveSpeaker) }
    expect("warns after three missed polls", warnings, [nil, nil, nil, "Den", "Den"])
    let silent = await poll()
    expect("track kept", silent?.title, "Song at 10.0.0.1")
    expect("old position not repeated", silent?.position, nil)

    do {
        try await sonos.pause()
        expect("pausing a silent speaker fails", false, true)
    } catch {
        expect("pausing a silent speaker is explained", PlayerCommand.pause.failureMessage(player: "Den", error: error), "Couldn't pause: Den didn't respond")
    }

    clock += 300
    expect("kept for as long as another speaker answers", await poll()?.unresponsiveSpeaker, "Den")

    FakeSpeakers.silent = []
    let back = await poll()
    expect("warning gone once it answers", back?.unresponsiveSpeaker, nil)
    expect("live position again", back?.position, 10)

    FakeSpeakers.silent = ["10.0.0.1", "10.0.0.2"]
    clock += 59
    expect("held just under a minute with no speaker answering", await poll()?.title, "Song at 10.0.0.1")
    clock += 2
    expect("dropped after a minute", await poll()?.title, nil)

    FakeSpeakers.silent = []
    for _ in 0..<2 { _ = await poll() }
    FakeSpeakers.silent = ["10.0.0.1"]
    for _ in 0..<5 { _ = await poll() }
    FakeSpeakers.states["10.0.0.2"] = "PLAYING"
    expect("another room playing takes over", await poll()?.title, "Song at 10.0.0.2")
}

Task { @MainActor in
    await speakerTests()
    print(failures == 0 ? "\nall passed" : "\n\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run()
