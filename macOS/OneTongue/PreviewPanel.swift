import Cocoa

/// The small floating panel under the cursor that shows what you typed in
/// English while the translation appears inline in the text field.
///
/// Layout is done by hand (measured text plus fixed padding) so the padding is
/// exactly even on every side. It fades and slides in, eases between sizes as
/// you type, and fades out; with "Reduce motion" on, it only fades.
@MainActor
final class PreviewPanel {
    static let shared = PreviewPanel()

    private enum Layout {
        static let padding = NSEdgeInsets(top: 8, left: 12, bottom: 9, right: 12)
        static let lineSpacing: CGFloat = 3
        static let minWidth: CGFloat = 180
        static let maxWidth: CGFloat = 520
        static let cornerRadius: CGFloat = 10
        /// Distance between the caret and the panel.
        static let gap: CGFloat = 6
    }

    private enum Motion {
        static let appear: TimeInterval = 0.16
        static let resize: TimeInterval = 0.09
        static let disappear: TimeInterval = 0.12
        /// How far the panel slides while appearing.
        static let slide: CGFloat = 5
    }

    private let panel: NSPanel
    private let background = NSVisualEffectView()
    private let sourceLabel = NSTextField(labelWithString: "")
    private let meaningLabel = NSTextField(labelWithString: "")
    private let optionsLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var isShown = false
    private var hideWork: DispatchWorkItem?

    private init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Layout.minWidth, height: 44),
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
        panel.animationBehavior = .none  // we animate ourselves

        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = Layout.cornerRadius
        background.layer?.cornerCurve = .continuous
        background.layer?.masksToBounds = true
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor.separatorColor.cgColor

        // English as typed: one line, cut from the start so the newest words stay visible.
        sourceLabel.font = .systemFont(ofSize: 13)
        sourceLabel.textColor = .labelColor
        sourceLabel.lineBreakMode = .byTruncatingHead
        sourceLabel.maximumNumberOfLines = 1
        sourceLabel.cell?.usesSingleLineMode = true

        // What the translation means, translated back: one line, cut at the end.
        meaningLabel.font = .systemFont(ofSize: 12)
        meaningLabel.textColor = .labelColor.withAlphaComponent(0.75)
        meaningLabel.lineBreakMode = .byTruncatingTail
        meaningLabel.maximumNumberOfLines = 1
        meaningLabel.cell?.usesSingleLineMode = true

        // Other ways to say it (after ↓): one line each, the chosen one highlighted.
        optionsLabel.maximumNumberOfLines = 0
        optionsLabel.cell?.wraps = false
        optionsLabel.cell?.truncatesLastVisibleLine = true

        // Status: up to two lines (error messages can be long).
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byWordWrapping
        statusLabel.maximumNumberOfLines = 2
        statusLabel.cell?.truncatesLastVisibleLine = true

        background.addSubview(sourceLabel)
        background.addSubview(meaningLabel)
        background.addSubview(optionsLabel)
        background.addSubview(statusLabel)
        panel.contentView = background
    }

    // MARK: - Public

    /// Shows `source`, what the translation means (if known) and a status line next to
    /// `caret` (in screen coordinates).
    func show(
        source: String,
        meaning: String? = nil,
        options: [String]? = nil,
        selected: Int = 0,
        status: String,
        near caret: NSRect
    ) {
        hideWork?.cancel()
        hideWork = nil
        sourceLabel.stringValue = source
        sourceLabel.isHidden = source.isEmpty
        meaningLabel.stringValue = meaning.map { "Means: \($0)" } ?? ""
        meaningLabel.isHidden = meaning?.isEmpty ?? true
        optionsLabel.attributedStringValue = Self.optionsText(options ?? [], selected: selected)
        optionsLabel.isHidden = options?.isEmpty ?? true
        statusLabel.stringValue = status

        let size = layoutLabels()
        let (origin, isBelowCaret) = placement(for: size, near: caret)
        let frame = NSRect(origin: origin, size: size)

        if isShown {
            resize(to: frame)
        } else {
            appear(at: frame, slidingDown: isBelowCaret)
        }
    }

    /// Shows a short message, then hides it.
    func flash(_ message: String, near caret: NSRect) {
        show(source: "", status: message, near: caret)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.hide() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func hide() {
        hideWork?.cancel()
        hideWork = nil
        guard isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.disappear
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // Only hide if nothing showed the panel again meanwhile.
                guard let self, !self.isShown else { return }
                self.panel.orderOut(nil)
            }
        }
    }

    // MARK: - Animation

    private var reduceMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private func appear(at frame: NSRect, slidingDown: Bool) {
        isShown = true
        var start = frame
        if !reduceMotion {
            // Start slightly closer to the caret and drift into place.
            start.origin.y += slidingDown ? Motion.slide : -Motion.slide
        }
        panel.setFrame(start, display: false)
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.appear
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
    }

    private func resize(to frame: NSRect) {
        guard frame != panel.frame else { return }
        // Big jumps (the caret moved to another line or window) snap; small changes glide.
        let jump = abs(frame.minY - panel.frame.minY) > 30 || abs(frame.minX - panel.frame.minX) > 60
        if reduceMotion || jump {
            panel.setFrame(frame, display: true)
            panel.alphaValue = 1
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.resize
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            context.allowsImplicitAnimation = true
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
    }

    // MARK: - Layout

    /// Positions the labels and returns the panel size, with even padding on all sides.
    private func layoutLabels() -> NSSize {
        let pad = Layout.padding
        let maxTextWidth = Layout.maxWidth - pad.left - pad.right
        let unbounded = NSRect(x: 0, y: 0, width: maxTextWidth, height: .greatestFiniteMagnitude)

        func measure(_ label: NSTextField) -> NSSize {
            guard !label.isHidden, let cell = label.cell else { return .zero }
            let size = cell.cellSize(forBounds: unbounded)
            return NSSize(width: min(ceil(size.width), maxTextWidth), height: ceil(size.height))
        }

        let lines: [(NSTextField, NSSize)] = [sourceLabel, meaningLabel, optionsLabel, statusLabel]
            .map { ($0, measure($0)) }
            .filter { $0.1.height > 0 }
        let textWidth = max(lines.map(\.1.width).max() ?? 0, Layout.minWidth - pad.left - pad.right)
        let spacing = Layout.lineSpacing * CGFloat(max(0, lines.count - 1))
        let height = pad.top + lines.map(\.1.height).reduce(0, +) + spacing + pad.bottom
        let size = NSSize(width: pad.left + textWidth + pad.right, height: height)

        // AppKit's y axis points up: lay out from the top.
        var y = height - pad.top
        for (label, lineSize) in lines {
            y -= lineSize.height
            label.frame = NSRect(x: pad.left, y: y, width: textWidth, height: lineSize.height)
            y -= Layout.lineSpacing
        }
        return size
    }

    /// One line per option; the chosen one is bold, in the accent color, with a marker.
    private static func optionsText(_ options: [String], selected: Int) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.paragraphSpacing = 3
        let text = NSMutableAttributedString()
        for (index, option) in options.enumerated() {
            let isSelected = index == selected
            let line = (isSelected ? "›  " : "    ") + option + (index < options.count - 1 ? "\n" : "")
            text.append(NSAttributedString(string: line, attributes: [
                .font: isSelected ? NSFont.systemFont(ofSize: 13, weight: .semibold) : NSFont.systemFont(ofSize: 13),
                .foregroundColor: isSelected ? NSColor.controlAccentColor : NSColor.labelColor,
                .paragraphStyle: paragraph,
            ]))
        }
        return text
    }

    /// Below the caret when there's room, otherwise above it. Kept on screen.
    private func placement(for size: NSSize, near caret: NSRect) -> (NSPoint, isBelowCaret: Bool) {
        // Some apps can't report the caret; fall back to the mouse pointer.
        let anchor = caret == .zero ? NSRect(origin: NSEvent.mouseLocation, size: .zero) : caret
        var origin = NSPoint(x: anchor.minX, y: anchor.minY - size.height - Layout.gap)
        var below = true
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            if origin.y < visible.minY {
                origin.y = anchor.maxY + Layout.gap
                below = false
            }
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        }
        return (origin, below)
    }
}
