import Cocoa

/// The small floating panel under the cursor that shows what you typed in
/// English while the translation appears inline in the text field.
@MainActor
final class PreviewPanel {
    static let shared = PreviewPanel()

    private let panel: NSPanel
    private let sourceLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let stack: NSStackView
    private var hideWork: DispatchWorkItem?

    private init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        sourceLabel.font = .systemFont(ofSize: 13)
        sourceLabel.textColor = .labelColor
        sourceLabel.lineBreakMode = .byTruncatingHead
        sourceLabel.maximumNumberOfLines = 2
        sourceLabel.preferredMaxLayoutWidth = 480

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 2
        statusLabel.preferredMaxLayoutWidth = 480

        stack = NSStackView(views: [sourceLabel, statusLabel])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 6, left: 10, bottom: 6, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 8
        background.layer?.masksToBounds = true
        background.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: background.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: background.trailingAnchor),
            stack.topAnchor.constraint(equalTo: background.topAnchor),
            stack.bottomAnchor.constraint(equalTo: background.bottomAnchor),
        ])
        panel.contentView = background
    }

    /// Shows `source` and a status line just below `caret` (in screen coordinates).
    func show(source: String, status: String, near caret: NSRect) {
        hideWork?.cancel()
        sourceLabel.stringValue = source
        sourceLabel.isHidden = source.isEmpty
        statusLabel.stringValue = status

        let fitting = stack.fittingSize
        let size = NSSize(width: min(max(fitting.width, 160), 500), height: fitting.height)
        panel.setContentSize(size)
        panel.setFrameOrigin(origin(for: size, near: caret))
        panel.orderFrontRegardless()
    }

    /// Shows a short message, then hides it.
    func flash(_ message: String, near caret: NSRect) {
        show(source: "", status: message, near: caret)
        let work = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        panel.orderOut(nil)
    }

    private func origin(for size: NSSize, near caret: NSRect) -> NSPoint {
        // Some apps can't report the caret; fall back to the mouse pointer.
        let anchor = caret == .zero ? NSRect(origin: NSEvent.mouseLocation, size: .zero) : caret
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - 6)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            if origin.y < visible.minY { origin.y = anchor.maxY + 6 }  // no room below: go above
            origin.x = min(max(origin.x, visible.minX), visible.maxX - size.width)
        }
        return origin
    }
}
