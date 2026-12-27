import AppKit
import SwiftUI

/// The search field used across the panel, with a cross to empty it.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var onSubmit: () -> Void = {}

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.ui(10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.ui(11))
                .foregroundStyle(.white)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.ui(10))
                        .foregroundStyle(.white.opacity(0.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Clear")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 22)
        .frame(maxWidth: .infinity)
        .background(Capsule().fill(Color.white.opacity(0.1)))
    }
}

struct PanelIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Up and down arrows while typing in the panel, for moving through results without leaving the
/// search field. The field's editor swallows arrows before SwiftUI's key handlers can be relied
/// on to see them, so they are caught as events. Put it in the background of the list.
struct ArrowKeys: NSViewRepresentable {
    /// -1 for up, 1 for down. Return whether it was used; otherwise the field gets the key.
    var move: (Int) -> Bool

    @MainActor
    final class Coordinator {
        var move: (Int) -> Bool = { _ in false }
        var monitor: Any?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let coordinator = context.coordinator
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator] event in
            let used = MainActor.assumeIsolated { () -> Bool in
                let step: Int
                switch event.keyCode {
                case 125: step = 1
                case 126: step = -1
                default: return false
                }
                // Only in the notch's own field, and not while an input method is using the arrows.
                guard event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]),
                      event.window is NSPanel,
                      let editor = event.window?.firstResponder as? NSTextView, !editor.hasMarkedText(),
                      let coordinator
                else { return false }
                return coordinator.move(step)
            }
            return used ? nil : event
        }
        return NSView()
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.move = move
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
    }
}
