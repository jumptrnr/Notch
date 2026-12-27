import SwiftUI

/// Making a playlist: describe it, watch the songs arrive, drop the ones that don't belong, then
/// play it on the speakers, save it to Spotify, or both. The result stays until it is replaced.
struct CreatePlaylistView: View {
    @ObservedObject var generator: PlaylistGenerator
    @ObservedObject var browser: MediaBrowser
    @ObservedObject var media: MediaController
    let openQueue: () -> Void

    @AppStorage("playlistSongCount") private var songCount = PlaylistGenerator.songCount

    var body: some View {
        switch generator.phase {
        case .idle, .failed: composer
        case .generating, .complete: result
        }
    }

    // MARK: Describing it

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: "wand.and.stars")
                    .font(.ui(11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                TextField("Describe it: a mood, an artist, an occasion…", text: $generator.draft)
                    .textFieldStyle(.plain)
                    .font(.ui(12))
                    .foregroundStyle(.white)
                    .onSubmit(make)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.1)))

            HStack(spacing: 4) {
                Text("Songs")
                    .font(.ui(10))
                    .foregroundStyle(.white.opacity(0.55))
                ForEach(PlaylistGenerator.songCounts, id: \.self) { count in
                    FilterChip(text: "\(count)", selected: songCount == count) { songCount = count }
                }
                Spacer(minLength: 0)
                Button(action: make) {
                    Chip(icon: "wand.and.stars", text: "Make playlist", filled: true)
                }
                .buttonStyle(.plain)
                .disabled(!generator.canGenerate)
                .opacity(generator.canGenerate ? 1 : 0.4)
            }

            if generator.phase == .failed, let error = generator.error {
                Text(error)
                    .font(.ui(10))
                    .foregroundStyle(.red.opacity(0.9))
                    .lineLimit(3)
            }

            SectionTitle(text: "Ideas")
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ideas, id: \.self) { idea in
                    // Fills the field rather than sending: the service allows only so many a day.
                    Button {
                        generator.draft = idea
                    } label: {
                        Text(idea)
                            .font(.ui(10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .frame(height: 20)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var ideas: [String] {
        var ideas: [String] = []
        if media.hasTrack, !media.title.isEmpty, !media.artist.isEmpty {
            ideas.append("Songs like \(media.title) by \(media.artist)")
            ideas.append("Artists similar to \(media.artist)")
        }
        return Array((ideas + ["Upbeat songs for cooking dinner", "Quiet instrumentals to work to", "90s songs everyone knows"]).prefix(4))
    }

    private func make() {
        guard generator.canGenerate else { return }
        generator.generate(generator.draft, songCount: songCount)
    }

    // MARK: The songs

    private var starting: Bool { browser.startingID == "generated" }

    private var result: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    if generator.phase == .complete, !generator.isLocked {
                        TextField("Playlist name", text: $generator.name)
                            .textFieldStyle(.plain)
                            .font(.ui(12, weight: .semibold))
                            .foregroundStyle(.white)
                            .help("Click to rename")
                    } else {
                        Text(generator.name.isEmpty ? "Making a playlist…" : generator.name)
                            .font(.ui(12, weight: .semibold))
                            .lineLimit(1)
                    }
                    Text(subtitle)
                        .font(.ui(9))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if generator.phase == .generating {
                    ProgressView().controlSize(.mini)
                    PanelIconButton(symbol: "xmark", help: "Stop") { generator.reset() }
                } else {
                    saveButton
                    Button {
                        browser.playGenerated { started in if started { openQueue() } }
                    } label: {
                        Chip(icon: starting ? "hourglass" : "play.fill", text: "Play", filled: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(browser.startingID != nil || generator.tracks.isEmpty)
                    .help("Play on \(browser.targetGroup?.label ?? "the chosen speakers")")
                    PanelIconButton(symbol: "arrow.counterclockwise", help: "Start over with this description") { generator.reset() }
                }
            }
            .frame(height: 30)
            if case .failed(let error) = generator.saving {
                Text(error)
                    .font(.ui(9))
                    .foregroundStyle(.red.opacity(0.9))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ScrollView(.vertical) {
                LazyVStack(spacing: 2) {
                    ForEach(Array(generator.tracks.enumerated()), id: \.element.id) { index, track in
                        GeneratedRow(track: track, number: index + 1,
                                     remove: generator.phase == .complete && !generator.isLocked ? { generator.remove(track) } : nil)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var saveButton: some View {
        Button {
            browser.saveGenerated()
        } label: {
            switch generator.saving {
            case .saving: Chip(icon: "hourglass", text: "Saving…")
            case .saved: Chip(icon: "checkmark", text: "Saved")
            case .no, .failed: Chip(icon: "plus", text: "Save to Spotify")
            }
        }
        .buttonStyle(.plain)
        .disabled(generator.saving == .saving || generator.saving == .saved || generator.tracks.isEmpty)
        .help("Keep it as a private playlist in your Spotify library")
    }

    private var subtitle: String {
        guard generator.phase == .generating else {
            return "\(generator.tracks.count) songs for “\(generator.prompt)”"
        }
        return generator.expected > 0
            ? "\(generator.tracks.count) of \(generator.expected) found · \(generator.status)"
            : generator.status
    }
}

private struct GeneratedRow: View {
    let track: GeneratedTrack
    let number: Int
    /// nil while the list can't be edited.
    let remove: (() -> Void)?

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.ui(9, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.4))
                .frame(width: 16, alignment: .trailing)
            Artwork(url: track.artworkURL, size: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(track.name)
                    .font(.ui(10, weight: .medium))
                    .lineLimit(1)
                Text(track.artist)
                    .font(.ui(9))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if hovering, let remove {
                PanelIconButton(symbol: "minus.circle", help: "Take \(track.name) out", action: remove)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.white.opacity(hovering ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

struct FilterChip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.ui(10, weight: selected ? .semibold : .medium))
                .foregroundStyle(.white.opacity(selected ? 1 : 0.6))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 18)
                .background(Capsule().fill(Color.white.opacity(selected ? 0.2 : 0)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.ui(9, weight: .semibold))
            .foregroundStyle(.white.opacity(0.5))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
