import AppKit
import SwiftUI

/// One playlist or favourite as a row: artwork, a name with room to be read, and where it's from.
struct LibraryRow: View {
    let entry: LibraryEntry
    /// Picked out with the arrow keys; Return plays it.
    var selected = false
    let starting: Bool
    let disabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Artwork(url: entry.artworkURL, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                        .font(.ui(11, weight: .semibold))
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.ui(9))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if starting {
                    ProgressView().controlSize(.mini)
                } else if hovering || selected {
                    Image(systemName: "play.fill")
                        .font(.ui(8, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.white))
                }
            }
            .padding(4)
            .padding(.trailing, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(selected ? 0.18 : hovering ? 0.12 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .help("Play \(entry.title)")
        .contextMenu {
            Button("Play", action: action)
            if let url = entry.spotifyURL {
                Button("Open in Spotify") { NSWorkspace.shared.open(url) }
            }
        }
    }
}

/// Square artwork with a note behind it until it loads.
struct Artwork: View {
    let url: String
    let size: CGFloat

    var body: some View {
        ZStack {
            Color.white.opacity(0.1)
            Image(systemName: "music.note")
                .font(.ui(size / 3))
                .foregroundStyle(.white.opacity(0.4))
            if !url.isEmpty, let url = URL(string: url) {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().aspectRatio(contentMode: .fill)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
