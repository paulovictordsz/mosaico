import AppKit

/// Um desenho clicável na grade do menu.
final class LayoutCell: NSView {
    static let size = NSSize(width: 62, height: 46)
    private let index: Int
    private let root: Node
    private let onPick: (Int) -> Void
    private var hot = false { didSet { needsDisplay = true } }

    init(index: Int, preset: Preset, onPick: @escaping (Int) -> Void) {
        self.index = index
        self.root = preset.build()
        self.onPick = onPick
        super.init(frame: NSRect(origin: .zero, size: LayoutCell.size))
        toolTip = index < 9 ? "\(preset.title)  (⌃⌥⌘\(index + 1))" : preset.title
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(preset.title)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if hot {
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7).fill()
        }
        root.layout(in: bounds.insetBy(dx: 10, dy: 9), gap: 2.5)
        (hot ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.72)).setFill()
        for leaf in root.leaves {
            NSBezierPath(roundedRect: leaf.frame, xRadius: 2.5, yRadius: 2.5).fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func mouseEntered(with event: NSEvent) { hot = true }
    override func mouseExited(with event: NSEvent) { hot = false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        hot = false
        enclosingMenuItem?.menu?.cancelTracking()
        let pick = onPick, i = index
        DispatchQueue.main.async { pick(i) }
    }
}

/// Grade com todos os desenhos, usada como item do menu.
func makeLayoutPicker(onPick: @escaping (Int) -> Void) -> NSView {
    let columns = 4
    let pad: CGFloat = 12
    let rows = Int((Double(presets.count) / Double(columns)).rounded(.up))
    let width = pad * 2 + CGFloat(columns) * LayoutCell.size.width
    let titleH: CGFloat = 22, hintH: CGFloat = 20
    let height = titleH + CGFloat(rows) * LayoutCell.size.height + hintH + 6
    let view = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))

    func label(_ text: String, y: CGFloat, h: CGFloat, color: NSColor) {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        l.textColor = color
        l.frame = NSRect(x: pad + 4, y: y, width: width - pad * 2 - 8, height: h)
        view.addSubview(l)
    }
    // A view do menu tem a origem embaixo: o título vai no topo.
    label("Escolha o desenho desta tela", y: height - titleH, h: 16, color: .secondaryLabelColor)
    for (i, p) in presets.enumerated() {
        let cell = LayoutCell(index: i, preset: p, onPick: onPick)
        let row = i / columns, col = i % columns
        cell.setFrameOrigin(NSPoint(x: pad + CGFloat(col) * LayoutCell.size.width,
                                    y: height - titleH - CGFloat(row + 1) * LayoutCell.size.height))
        view.addSubview(cell)
    }
    label("Depois, arraste janelas para as zonas", y: 6, h: 16, color: .tertiaryLabelColor)
    return view
}
