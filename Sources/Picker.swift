import AppKit

/// Um desenho clicável na grade do menu.
final class LayoutCell: NSView {
    static let size = NSSize(width: 62, height: 46)
    private let index: Int
    private let root: Node?
    private let onPick: (Int) -> Void
    private var hot = false { didSet { needsDisplay = true } }

    /// `preset` nil: a célula "+" que abre o editor de desenhos.
    init(index: Int, preset: Preset?, onPick: @escaping (Int) -> Void) {
        self.index = index
        self.root = preset?.build()
        self.onPick = onPick
        super.init(frame: NSRect(origin: .zero, size: LayoutCell.size))
        let title = preset?.title ?? "Criar ou editar desenhos…"
        toolTip = preset != nil && index < 9 ? "\(title)  (⌃⌥⌘\(index + 1))" : title
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if hot {
            NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 7, yRadius: 7).fill()
        }
        let color = hot ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.72)
        guard let root else {
            // Célula "+": contorno tracejado com um sinal de mais.
            let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 10.75, dy: 9.75), xRadius: 2.5, yRadius: 2.5)
            color.setStroke()
            box.lineWidth = 1.5
            box.setLineDash([3, 2.5], count: 2, phase: 0)
            box.stroke()
            let plus = NSBezierPath()
            plus.move(to: CGPoint(x: bounds.midX - 5, y: bounds.midY)); plus.line(to: CGPoint(x: bounds.midX + 5, y: bounds.midY))
            plus.move(to: CGPoint(x: bounds.midX, y: bounds.midY - 5)); plus.line(to: CGPoint(x: bounds.midX, y: bounds.midY + 5))
            plus.lineWidth = 1.8
            plus.lineCapStyle = .round
            plus.stroke()
            return
        }
        root.layout(in: bounds.insetBy(dx: 10, dy: 9), gap: 2.5)
        color.setFill()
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
/// `onEdit`: se houver, a grade termina com uma célula "+" que abre o editor de desenhos.
func makeLayoutPicker(onPick: @escaping (Int) -> Void, onEdit: (() -> Void)? = nil) -> NSView {
    let columns = 4
    let pad: CGFloat = 12
    let layouts = allLayouts()
    var cells: [Preset?] = layouts
    if onEdit != nil { cells.append(nil) }
    let rows = Int((Double(cells.count) / Double(columns)).rounded(.up))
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
    for (i, p) in cells.enumerated() {
        let cell = LayoutCell(index: i, preset: p, onPick: p == nil ? { _ in onEdit?() } : onPick)
        let row = i / columns, col = i % columns
        cell.setFrameOrigin(NSPoint(x: pad + CGFloat(col) * LayoutCell.size.width,
                                    y: height - titleH - CGFloat(row + 1) * LayoutCell.size.height))
        view.addSubview(cell)
    }
    label("Depois, arraste janelas para as zonas", y: 6, h: 16, color: .tertiaryLabelColor)
    return view
}
