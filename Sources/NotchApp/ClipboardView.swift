import AppKit
import SwiftUI

/// What has been copied lately, newest first. Click a row to put it back on the clipboard.
struct ClipboardView: View {
    @ObservedObject var clipboard: ClipboardModel

    var body: some View {
        VStack(spacing: 8) {
            header
            let shown = clipboard.shown
            if clipboard.isDenied {
                placeholder("hand.raised", "Notch isn't allowed to read the clipboard. Allow it in System Settings › Privacy & Security.")
            } else if clipboard.history.items.isEmpty {
                placeholder(clipboard.isPaused ? "pause.circle" : "doc.on.clipboard",
                            clipboard.isPaused ? "Paused. Nothing you copy is being kept." : "Copy something and it shows up here.")
            } else if shown.isEmpty {
                placeholder("magnifyingglass", "Nothing copied matches “\(clipboard.query)”")
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 3) {
                        ForEach(shown) { item in
                            ClipboardRow(item: item, thumbnail: clipboard.thumbnails[item.id],
                                         copied: clipboard.copiedID == item.id, clipboard: clipboard)
                        }
                    }
                    .padding(.bottom, 4)
                }
                .scrollIndicators(.hidden)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(spacing: 6) {
            SearchField(prompt: "Search what you've copied", text: $clipboard.query)
            PanelIconButton(symbol: clipboard.isPaused ? "play.fill" : "pause.fill",
                            help: clipboard.isPaused ? "Resume keeping what you copy" : "Pause: stop keeping what you copy") {
                clipboard.isPaused.toggle()
            }
            PanelIconButton(symbol: "trash", help: "Clear the history") { clipboard.clear() }
                .disabled(clipboard.history.items.isEmpty)
        }
        .frame(height: 22)
    }

    private func placeholder(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.ui(18))
            Text(text)
                .font(.ui(11))
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.5))
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    let thumbnail: NSImage?
    let copied: Bool
    let clipboard: ClipboardModel

    @State private var hovering = false

    var body: some View {
        Button {
            clipboard.copy(item)
        } label: {
            HStack(spacing: 9) {
                icon
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.preview)
                        .font(.ui(11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(copied ? "Copied" : caption)
                        .font(.ui(9))
                        .foregroundStyle(copied ? Color.green : Color.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if copied || hovering {
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.ui(11))
                        .foregroundStyle(copied ? Color.green : Color.white.opacity(0.6))
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.white.opacity(hovering ? 0.13 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tooltip)
        .contextMenu {
            Button("Copy") { clipboard.copy(item) }
            switch item.content {
            case .link(let url):
                Button("Open Link") { NSWorkspace.shared.open(url) }
            case .files(let urls):
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            case .text, .image:
                EmptyView()
            }
            Divider()
            Button("Remove") { clipboard.remove(item) }
        }
    }

    @ViewBuilder
    private var icon: some View {
        ZStack {
            Color.white.opacity(0.1)
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: symbol)
                    .font(.ui(11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(width: thumbnail == nil ? 26 : 44, height: thumbnail == nil ? 26 : 30)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    private var symbol: String {
        switch item.content {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .files(let urls): return urls.count == 1 ? "doc" : "doc.on.doc"
        case .image: return "photo"
        }
    }

    private var caption: String {
        let age = CodesView.age(of: item.copiedAt)
        return item.source.isEmpty ? age : "\(item.source) · \(age)"
    }

    /// Enough of the original, line breaks and all, to tell two similar snippets apart.
    private var tooltip: String {
        if case .text(let text) = item.content { return String(text.prefix(1000)) }
        return item.preview
    }
}
