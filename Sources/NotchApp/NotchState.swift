import SwiftUI

enum NotchTab: Hashable {
    case nowPlaying
    case codes
    case shelf
    case clipboard
    /// A plug-in's tab, by the plug-in's id.
    case plugin(String)

    var isPlugin: Bool {
        if case .plugin = self { return true }
        return false
    }
}

/// Shared geometry + open/closed state, read by both SwiftUI and the AppKit hosting view.
@MainActor
final class NotchState: ObservableObject {
    /// Expand/collapse animation. Owned here because the pointer tracking that drives `isOpen`
    /// lives in `AppDelegate`, not in the view.
    static let toggle = Animation.spring(response: 0.35, dampingFraction: 0.78)

    @Published var isOpen = false
    @Published var selectedTab: NotchTab = .nowPlaying
    /// Whether the Now Playing tab has its lyrics panel out. Published because the open panel
    /// grows to make room for it, and `chromeRect` is what decides where clicks land.
    @Published var showLyrics = false
    /// Whether the Sonos speakers panel is out instead. It takes the lyrics panel's slot, so the
    /// two are never out together.
    @Published var showSpeakers = false
    /// Whether the Now Playing tab shows the library browser instead of the track. Tall as well.
    @Published var showBrowser = false
    /// Whether the Sonos queue is out in the lyrics panel's slot.
    @Published var showQueue = false

    /// Size of the notch chrome when collapsed (matches the hardware notch when present).
    private(set) var closedSize: CGSize
    /// Size of the expanded panel with the lyrics panel stowed.
    private(set) var compactOpenSize: CGSize
    /// How much taller the panel gets with the lyrics or speakers panel showing.
    private(set) var lyricsHeight: CGFloat
    /// Size of the host window (must contain the tallest open panel with margin).
    private(set) var windowSize: CGSize

    /// Size of the expanded panel as it currently stands. Plug-in tabs and the clipboard always
    /// get the tall panel: a list of anything needs more than the compact height holds.
    var openSize: CGSize {
        guard showLyrics || showSpeakers || showQueue || showBrowser || selectedTab.isPlugin || selectedTab == .clipboard else { return compactOpenSize }
        return CGSize(width: compactOpenSize.width, height: compactOpenSize.height + lyricsHeight)
    }

    init(closedSize: CGSize, compactOpenSize: CGSize, lyricsHeight: CGFloat, windowSize: CGSize) {
        self.closedSize = closedSize
        self.compactOpenSize = compactOpenSize
        self.lyricsHeight = lyricsHeight
        self.windowSize = windowSize
    }

    func updateSizes(closed: CGSize, compactOpen: CGSize, lyricsHeight: CGFloat, window: CGSize) {
        closedSize = closed
        compactOpenSize = compactOpen
        self.lyricsHeight = lyricsHeight
        windowSize = window
    }

    /// The notch chrome's rect within `bounds`, which may be the hosting view's bounds or the
    /// panel's screen frame. The chrome is pinned to the top edge and horizontally centered, so
    /// `flipped` decides which end is "top" — `NSHostingView` is flipped, screen space is not.
    func chromeRect(in bounds: CGRect, flipped: Bool) -> CGRect {
        let size = isOpen ? openSize : closedSize
        return CGRect(
            x: bounds.midX - size.width / 2,
            y: flipped ? bounds.minY : bounds.maxY - size.height,
            width: size.width,
            height: size.height
        )
    }
}
