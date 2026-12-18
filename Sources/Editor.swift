import AppKit

// MARK: - Desenhos criados pelo usuário

/// Um desenho próprio: nome e árvore de zonas com as proporções.
struct CustomLayout {
    var id: String
    var title: String
    var tree: [String: Any]
}

extension Node {
    /// Árvore em formato que cabe nas preferências. Folha = dicionário vazio.
    var encoded: [String: Any] {
        isLeaf ? [:] : ["a": axis == .horizontal ? "H" : "V",
                        "r": ratios.map { Double($0) },
                        "c": children.map { $0.encoded }]
    }

    /// Refaz a árvore; nil se o conteúdo não for um desenho válido.
    static func decode(_ d: [String: Any], depth: Int = 0) -> Node? {
        guard depth <= 8 else { return nil }
        guard let kids = d["c"] as? [[String: Any]] else { return d.isEmpty ? Node() : nil }
        guard kids.count >= 2, kids.count <= maxEditorZones,
              let a = d["a"] as? String, a == "H" || a == "V",
              let r = d["r"] as? [Double], r.count == kids.count,
              abs(r.reduce(0, +) - 1) < 0.01, r.allSatisfy({ $0 > 0.02 }) else { return nil }
        let children = kids.compactMap { decode($0, depth: depth + 1) }
        guard children.count == kids.count else { return nil }
        let n = Node(a == "H" ? .horizontal : .vertical, children)
        n.ratios = r.map { CGFloat($0) }
        return n
    }
}

let maxEditorZones = 12

enum CustomLayouts {
    private static let key = "customLayouts"

    static func load() -> [CustomLayout] {
        let raw = UserDefaults.standard.array(forKey: key) as? [[String: Any]] ?? []
        return raw.compactMap { d in
            guard let id = d["id"] as? String, let title = d["title"] as? String,
                  let tree = d["tree"] as? [String: Any],
                  let root = Node.decode(tree), root.leaves.count <= maxEditorZones else { return nil }
            return CustomLayout(id: id, title: title, tree: tree)
        }
    }

    static func save(_ list: [CustomLayout]) {
        UserDefaults.standard.set(list.map { ["id": $0.id, "title": $0.title, "tree": $0.tree] }, forKey: key)
    }
}

/// Os desenhos que vêm com o app seguidos dos criados pelo usuário.
func allLayouts() -> [Preset] {
    presets + CustomLayouts.load().map { c in
        Preset(title: c.title, build: { Node.decode(c.tree) ?? Node() }, key: "c." + c.id)
    }
}

// MARK: - Área de desenho

/// Mostra as zonas do desenho. Passar o mouse numa zona mostra os botões de dividir
/// e remover; as linhas entre as zonas podem ser arrastadas.
final class EditorCanvas: NSView {
    var root = Node(.horizontal, [Node(), Node()]) { didSet { hover = nil; needsDisplay = true } }
    var onChange: (() -> Void)?
    private let gap: CGFloat = 6
    private let minZone: CGFloat = 46
    private weak var hover: Node?
    private var hotButton: Int?
    private var drag: (spec: DividerSpec, start: CGFloat)?

    private enum Action: Int { case splitSide, splitStack, remove }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var area: CGRect { bounds.insetBy(dx: 8, dy: 8) }

    private func relayout() { root.layout(in: area, gap: gap) }

    /// Menor tamanho, na área de desenho, que este trecho aceita no eixo dado.
    private func minLength(_ n: Node, _ along: Axis) -> CGFloat {
        if n.isLeaf { return minZone }
        let parts = n.children.map { minLength($0, along) }
        return n.axis == along ? parts.reduce(0, +) + gap * CGFloat(n.children.count - 1) : (parts.max() ?? 0)
    }

    private func canDo(_ a: Action, on leaf: Node) -> Bool {
        let count = root.leaves.count
        switch a {
        case .remove: return count > 1
        case .splitSide: return count < maxEditorZones && leaf.frame.width >= minZone * 2 + gap
        case .splitStack: return count < maxEditorZones && leaf.frame.height >= minZone * 2 + gap
        }
    }

    /// Os três botões da zona, centralizados nela.
    private func buttons(for leaf: Node) -> [(Action, CGRect)] {
        let f = leaf.frame
        let across = f.width >= f.height
        let long = across ? f.width : f.height, short = across ? f.height : f.width
        let space: CGFloat = 6
        let side = max(12, min(30, (long - 16 - space * 2) / 3, short - 10))
        let total = side * 3 + space * 2
        return [Action.splitSide, .splitStack, .remove].enumerated().map { i, a in
            let offset = -total / 2 + CGFloat(i) * (side + space)
            let origin = across ? CGPoint(x: f.midX + offset, y: f.midY - side / 2)
                                : CGPoint(x: f.midX - side / 2, y: f.midY + offset)
            return (a, CGRect(origin: origin, size: CGSize(width: side, height: side)))
        }
    }

    private func symbol(_ a: Action) -> String {
        switch a {
        case .splitSide: return "rectangle.split.2x1"
        case .splitStack: return "rectangle.split.1x2"
        case .remove: return "trash"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        relayout()
        NSColor.black.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        let whole = area
        for leaf in root.leaves {
            let hot = leaf === hover && drag == nil
            let path = NSBezierPath(roundedRect: leaf.frame, xRadius: 7, yRadius: 7)
            NSColor(white: 1, alpha: hot ? 0.20 : 0.11).setFill()
            path.fill()
            NSColor(white: 1, alpha: hot ? 0.75 : 0.32).setStroke()
            path.lineWidth = 1.5
            path.stroke()

            // Quanto da tela a zona ocupa.
            let w = Int((leaf.frame.width / whole.width * 100).rounded())
            let h = Int((leaf.frame.height / whole.height * 100).rounded())
            let text = NSAttributedString(string: "\(w)% × \(h)%", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                .foregroundColor: NSColor(white: 1, alpha: 0.6)])
            if text.size().width + 14 < leaf.frame.width, leaf.frame.height > 26 {
                text.draw(at: CGPoint(x: leaf.frame.minX + 8, y: leaf.frame.minY + 6))
            }

            guard hot else { continue }
            for (a, r) in buttons(for: leaf) {
                let enabled = canDo(a, on: leaf)
                let over = hotButton == a.rawValue && enabled
                (over ? NSColor.controlAccentColor : NSColor(white: 0, alpha: 0.55)).setFill()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
                let config = NSImage.SymbolConfiguration(pointSize: r.width * 0.5, weight: .medium)
                    .applying(.init(paletteColors: [NSColor(white: 1, alpha: enabled ? 1 : 0.3)]))
                if let img = NSImage(systemSymbolName: symbol(a), accessibilityDescription: nil)?
                    .withSymbolConfiguration(config) {
                    let s = img.size
                    img.draw(in: CGRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
                }
            }
        }
    }

    // MARK: Mouse

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    private func divider(at p: CGPoint) -> DividerSpec? {
        dividerSpecs(root, gap: gap).first { s in
            (s.node.axis == .horizontal ? s.rect.insetBy(dx: -3, dy: 0) : s.rect.insetBy(dx: 0, dy: -3)).contains(p)
        }
    }

    private func track(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        relayout()
        if let d = divider(at: p) {
            (d.node.axis == .horizontal ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown).set()
            hover = nil
            hotButton = nil
        } else {
            NSCursor.arrow.set()
            hover = root.leaves.first { $0.frame.contains(p) }
            hotButton = hover.flatMap { leaf in buttons(for: leaf).first { $0.1.contains(p) }?.0.rawValue }
            toolTip = nil
        }
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) { if drag == nil { track(event) } }
    override func mouseEntered(with event: NSEvent) { track(event) }
    override func mouseExited(with event: NSEvent) {
        guard drag == nil else { return }
        hover = nil
        hotButton = nil
        NSCursor.arrow.set()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        relayout()
        if let d = divider(at: p) {
            if event.clickCount == 2 {
                // Duplo clique: iguala as zonas desta divisão.
                d.node.ratios = d.node.children.map { _ in 1 / CGFloat(d.node.children.count) }
                changed()
                return
            }
            let pos = d.node.axis == .horizontal ? p.x : p.y
            let edge = d.node.axis == .horizontal ? d.rect.midX : d.rect.midY
            drag = (d, pos - edge)
            return
        }
        guard let leaf = root.leaves.first(where: { $0.frame.contains(p) }),
              let (a, _) = buttons(for: leaf).first(where: { $0.1.contains(p) }), canDo(a, on: leaf) else { return }
        perform(a, on: leaf)
    }

    /// Faz a ação de um botão na zona de número `index` (em ordem de leitura).
    func perform(action: Int, onZone index: Int) {
        relayout()
        guard let a = Action(rawValue: action), root.leaves.indices.contains(index) else { return }
        let leaf = root.leaves[index]
        if canDo(a, on: leaf) { perform(a, on: leaf) }
    }

    /// Diagnóstico: mostra os botões da zona `index`, como se o mouse estivesse nela.
    func showButtons(onZone index: Int) {
        relayout()
        hover = root.leaves.indices.contains(index) ? root.leaves[index] : nil
        hotButton = 0
        needsDisplay = true
    }

    private func perform(_ a: Action, on leaf: Node) {
        switch a {
        case .splitSide: root = insert(Node(), beside: leaf, edge: .right, root: root)
        case .splitStack: root = insert(Node(), beside: leaf, edge: .bottom, root: root)
        case .remove: if let r = removeLeaf(leaf, from: root) { root = r }
        }
        changed()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (spec, grab) = drag else { return }
        let p = convert(event.locationInWindow, from: nil)
        let node = spec.node, i = spec.index
        let horizontal = node.axis == .horizontal
        let total = node.usableLength(gap: gap)
        guard total > 0 else { return }
        var edge = (horizontal ? p.x : p.y) - grab
        // Encaixa em meios, terços e quartos da tela inteira quando passa perto.
        let whole = area
        let origin = horizontal ? whole.minX : whole.minY, length = horizontal ? whole.width : whole.height
        for k in 1..<12 {
            let snap = origin + length * CGFloat(k) / 12
            if abs(snap - edge) < 5 { edge = snap; break }
        }
        let first = node.children[i].frame
        let wanted = (edge - gap / 2 - (horizontal ? first.minX : first.minY)) / total
        let sum = node.ratios[i] + node.ratios[i + 1]
        let lo = minLength(node.children[i], node.axis) / total
        let hi = sum - minLength(node.children[i + 1], node.axis) / total
        guard lo <= hi else { return }
        node.ratios[i] = max(lo, min(hi, wanted))
        node.ratios[i + 1] = sum - node.ratios[i]
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard drag != nil else { return }
        drag = nil
        changed()
        track(event)
    }

    private func changed() {
        needsDisplay = true
        onChange?()
    }
}

// MARK: - Janela do editor

final class EditorController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private var window: NSWindow?
    private let canvas = EditorCanvas()
    private let chooser = NSPopUpButton(frame: .zero, pullsDown: false)
    private let nameField = NSTextField(string: "")
    private let deleteButton = NSButton(title: "Apagar", target: nil, action: nil)
    private let saveButton = NSButton(title: "Salvar", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private var layouts: [CustomLayout] = []
    /// Desenho em edição; nil = um desenho novo, ainda não salvo.
    private var editingID: String?
    private let onChange: () -> Void

    /// `onChange`: a lista de desenhos mudou (para refazer o menu).
    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    func show() {
        if window == nil { build() }
        layouts = CustomLayouts.load()
        select(id: nil)
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let width: CGFloat = 720, pad: CGFloat = 20
        // A área de desenho tem a proporção da tela principal.
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 16, height: 10)
        let canvasW = width - pad * 2
        let canvasH = min(430, max(260, (canvasW * screen.height / max(screen.width, 1)).rounded()))
        let height = pad + 28 + 14 + canvasH + 10 + 32 + 12 + 30 + pad

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Desenhos do Mosaico"
        w.isReleasedWhenClosed = false
        w.delegate = self
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        w.contentView = content
        var y = pad

        chooser.frame = NSRect(x: pad, y: y, width: 250, height: 28)
        chooser.target = self
        chooser.action = #selector(chooserChanged)
        content.addSubview(chooser)
        let nameLabel = NSTextField(labelWithString: "Nome")
        nameLabel.frame = NSRect(x: pad + 270, y: y + 5, width: 44, height: 18)
        nameLabel.textColor = .secondaryLabelColor
        content.addSubview(nameLabel)
        nameField.frame = NSRect(x: pad + 316, y: y + 2, width: width - pad * 2 - 316, height: 24)
        nameField.placeholderString = "Ex.: Código + navegador + conversa"
        nameField.delegate = self
        content.addSubview(nameField)
        y += 28 + 14

        canvas.frame = NSRect(x: pad, y: y, width: canvasW, height: canvasH)
        canvas.onChange = { [weak self] in self?.status.stringValue = "" }
        content.addSubview(canvas)
        y += canvasH + 10

        let hint = NSTextField(wrappingLabelWithString:
            "Passe o mouse numa zona para dividi-la ao meio (lado a lado ou em cima e embaixo) ou removê-la. Arraste as linhas entre as zonas para mudar os tamanhos; duplo clique numa linha iguala.")
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: pad, y: y, width: canvasW, height: 32)
        content.addSubview(hint)
        y += 32 + 12

        deleteButton.target = self
        deleteButton.action = #selector(deleteLayout)
        deleteButton.bezelStyle = .rounded
        deleteButton.frame = NSRect(x: pad - 6, y: y, width: 96, height: 30)
        content.addSubview(deleteButton)
        saveButton.target = self
        saveButton.action = #selector(saveLayout)
        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.frame = NSRect(x: width - pad - 110 + 6, y: y, width: 110, height: 30)
        content.addSubview(saveButton)
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        status.alignment = .right
        status.frame = NSRect(x: pad + 100, y: y + 7, width: width - pad * 2 - 100 - 116, height: 16)
        content.addSubview(status)
        window = w
    }

    /// Mostra no editor o desenho `id`, ou um desenho novo.
    private func select(id: String?) {
        editingID = layouts.contains { $0.id == id } ? id : nil
        chooser.removeAllItems()
        chooser.addItem(withTitle: "Novo desenho")
        if !layouts.isEmpty { chooser.menu?.addItem(.separator()) }
        for l in layouts {
            let item = NSMenuItem(title: l.title, action: nil, keyEquivalent: "")
            item.representedObject = l.id
            item.image = Node.decode(l.tree).map { thumbnail($0) }
            chooser.menu?.addItem(item)
        }
        if let current = layouts.first(where: { $0.id == editingID }) {
            chooser.selectItem(at: chooser.indexOfItem(withRepresentedObject: current.id))
            canvas.root = Node.decode(current.tree) ?? Node(.horizontal, [Node(), Node()])
            nameField.stringValue = current.title
        } else {
            chooser.selectItem(at: 0)
            canvas.root = Node(.horizontal, [Node(), Node()])
            nameField.stringValue = ""
        }
        deleteButton.isHidden = editingID == nil
        status.stringValue = ""
    }

    @objc private func chooserChanged() {
        select(id: chooser.selectedItem?.representedObject as? String)
    }

    @objc private func saveLayout() {
        var title = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty {
            let n = canvas.root.leaves.count
            title = n == 1 ? "Meu desenho (1 zona)" : "Meu desenho (\(n) zonas)"
        }
        title = String(title.prefix(60))
        let tree = canvas.root.encoded
        if let i = layouts.firstIndex(where: { $0.id == editingID }) {
            layouts[i].title = title
            layouts[i].tree = tree
            // As proporções lembradas eram do formato antigo.
            UserDefaults.standard.removeObject(forKey: "ratios.c." + layouts[i].id)
        } else {
            let new = CustomLayout(id: UUID().uuidString, title: title, tree: tree)
            layouts.append(new)
            editingID = new.id
        }
        CustomLayouts.save(layouts)
        onChange()
        select(id: editingID)
        status.stringValue = "Salvo. O desenho já está no menu do Mosaico."
    }

    @objc private func deleteLayout() {
        guard let i = layouts.firstIndex(where: { $0.id == editingID }) else { return }
        let a = NSAlert()
        a.messageText = "Apagar o desenho “\(layouts[i].title)”?"
        a.informativeText = "Ele sai do menu do Mosaico. Os mosaicos já montados continuam como estão."
        a.addButton(withTitle: "Apagar")
        a.addButton(withTitle: "Cancelar")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        UserDefaults.standard.removeObject(forKey: "ratios.c." + layouts[i].id)
        layouts.remove(at: i)
        CustomLayouts.save(layouts)
        onChange()
        select(id: nil)
    }

    /// Diagnóstico: imagem da janela com um desenho de exemplo e uma zona em destaque.
    func snapshot(steps: [(Int, Int)]) -> Data? {
        if window == nil { build() }
        select(id: nil)
        for (action, zone) in steps { canvas.perform(action: action, onZone: zone) }
        nameField.stringValue = "Código + navegador + conversa"
        canvas.showButtons(onZone: 2)
        guard let v = window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    var currentShape: String { canvas.root.shape }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
