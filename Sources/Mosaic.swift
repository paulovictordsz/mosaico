import AppKit

/// Quanto a área de pegar da divisória avança sobre cada janela vizinha.
let dividerOverlap: CGFloat = 3

/// Painel sem borda que nunca ativa o app nem vira janela principal.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private func makePanel(_ frame: CGRect) -> OverlayPanel {
    let p = OverlayPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                         backing: .buffered, defer: false)
    p.hidesOnDeactivate = false
    p.isReleasedWhenClosed = false
    p.hasShadow = false
    p.level = .normal
    p.animationBehavior = .none
    // .transient: não aparece como janela no Mission Control nem no alternador de apps.
    p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenNone]
    return p
}

/// Fundo preto atrás das janelas: dá a aparência de tela cheia e marca as zonas vazias.
final class BackdropView: NSView {
    weak var mosaic: Mosaic?
    /// Zonas sem janela, em coordenadas desta view.
    var emptyZones: [CGRect] = [] { didSet { if emptyZones != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        for z in emptyZones {
            let path = NSBezierPath(roundedRect: z.insetBy(dx: 6, dy: 6), xRadius: 12, yRadius: 12)
            NSColor(white: 1, alpha: 0.05).setFill()
            path.fill()
            NSColor(white: 1, alpha: 0.28).setStroke()
            path.lineWidth = 1.5
            path.setLineDash([7, 6], count: 2, phase: 0)
            path.stroke()
        }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }
    override func mouseDown(with event: NSEvent) { NSApp.preventWindowOrdering() }
    override func mouseUp(with event: NSEvent) { mosaic?.fixOrdering() }
}

/// A divisória arrastável entre duas janelas.
final class DividerView: NSView {
    weak var mosaic: Mosaic?
    var spec: DividerSpec? { didSet { needsDisplay = true } }
    private var hot = false { didSet { needsDisplay = true } }
    private var startMouse = CGPoint.zero
    private var startRatios: (CGFloat, CGFloat) = (0, 0)
    private var dragging = false

    private var cursor: NSCursor {
        spec?.node.axis == .vertical ? .resizeUpDown : .resizeLeftRight
    }

    override func draw(_ dirtyRect: NSRect) {
        let vertical = spec?.node.axis == .vertical
        let size = vertical ? CGSize(width: 36, height: 4) : CGSize(width: 4, height: 36)
        let pill = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        NSColor(white: 1, alpha: hot ? 0.9 : 0.35).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 2, yRadius: 2).fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) { cursor.set() }
    override func mouseMoved(with event: NSEvent) { cursor.set() }
    override func mouseEntered(with event: NSEvent) { hot = true; cursor.set() }
    override func mouseExited(with event: NSEvent) {
        guard !dragging else { return }
        hot = false
        NSCursor.arrow.set()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        guard let spec, let mosaic else { return }
        if event.clickCount == 2 {
            // Duplo clique: iguala as janelas desta divisão.
            spec.node.ratios = spec.node.children.map { _ in 1 / CGFloat(spec.node.children.count) }
            mosaic.apply()
            mosaic.onLayoutChanged?()
            return
        }
        dragging = true
        mosaic.beginAdjust()
        startMouse = NSEvent.mouseLocation
        startRatios = (spec.node.ratios[spec.index], spec.node.ratios[spec.index + 1])
    }

    override func mouseDragged(with event: NSEvent) {
        guard dragging, let spec, let mosaic else { return }
        cursor.set()
        let now = NSEvent.mouseLocation
        let delta = spec.node.axis == .horizontal ? now.x - startMouse.x : startMouse.y - now.y
        let start = startRatios
        mosaic.live { spec.node.moveDivider(spec.index, from: start, by: delta, gap: tileGap) }
    }

    override func mouseUp(with event: NSEvent) {
        guard dragging else { return }
        dragging = false
        mosaic?.dragging = false
        if !NSMouseInRect(NSEvent.mouseLocation, window?.frame ?? .zero, false) {
            hot = false
            NSCursor.arrow.set()
        }
        mosaic?.apply()
        mosaic?.fixOrdering()
        mosaic?.onLayoutChanged?()
    }
}

/// Onde uma janela arrastada vai se encaixar.
struct DropTarget {
    enum Kind {
        case into(Node)          // entra na zona sob o mouse
        case beside(Node, Edge)  // divide a zona sob o mouse
        case screenEdge(Edge)    // ocupa uma borda da tela inteira
    }
    let kind: Kind
    let preview: CGRect
}

private func slice(_ r: CGRect, _ edge: Edge, _ share: CGFloat) -> CGRect {
    switch edge {
    case .left: return CGRect(x: r.minX, y: r.minY, width: r.width * share, height: r.height)
    case .right: return CGRect(x: r.maxX - r.width * share, y: r.minY, width: r.width * share, height: r.height)
    case .top: return CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * share)
    case .bottom: return CGRect(x: r.minX, y: r.maxY - r.height * share, width: r.width, height: r.height * share)
    }
}

/// O mosaico de uma tela: zonas (árvore de divisões), janelas, fundo e divisórias.
final class Mosaic {
    let displayID: CGDirectDisplayID
    private(set) var root: Node
    private(set) var rect: CGRect
    let backdrop: OverlayPanel
    private(set) var dividers: [OverlayPanel] = []
    private var settleWork: DispatchWorkItem?
    var dragging = false
    /// Chamado quando não sobra nenhuma janela.
    var onEmpty: (() -> Void)?
    /// Chamado quando o usuário termina de mudar as proporções.
    var onLayoutChanged: (() -> Void)?
    /// A área de trabalho deste mosaico é a que está à vista na tela dele?
    var isSpaceActive: () -> Bool = { true }

    /// `root` já vem com as janelas nas zonas.
    init(screen: NSScreen, root: Node, rect: CGRect? = nil) {
        self.displayID = screen.displayID
        self.root = root
        let r = rect ?? screen.tilingRect
        self.rect = r
        backdrop = makePanel(flip(r))
        backdrop.isOpaque = true
        backdrop.backgroundColor = .black
        let view = BackdropView()
        view.mosaic = self
        backdrop.contentView = view
    }

    private func stack(_ leaf: Node) -> [Tile] { (leaf.tile.map { [$0] } ?? []) + leaf.under }

    /// Todas as janelas do mosaico: as visíveis de cada zona e as empilhadas atrás delas.
    var tiles: [Tile] { root.leaves.flatMap { stack($0) } }

    var zoneFrames: [CGRect] { root.leaves.map { $0.frame } }

    /// O mosaico está à vista (há fundo na tela) ou ainda não foi mostrado.
    var isOnActiveSpace: Bool { backdrop.isVisible }

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }

    private func leaf(of windowID: CGWindowID) -> Node? {
        root.leaves.first { leaf in stack(leaf).contains { $0.id == windowID } }
    }

    func tile(_ windowID: CGWindowID) -> Tile? { tiles.first { $0.id == windowID } }

    // MARK: Aplicar

    /// `except`: janela que o próprio usuário está redimensionando agora; não mexemos nela.
    func apply(live: Bool = false, force: Bool = false, except: CGWindowID? = nil) {
        root.layout(in: rect, gap: tileGap)
        for leaf in root.leaves {
            for tile in stack(leaf) where tile.id != except && (force || tile.lastSet != leaf.frame) {
                tile.setFrame(leaf.frame, quick: live)
            }
        }
        syncOverlays()
        guard !live else { return }
        // Lê o quadro real só depois que os apps terminam de se redimensionar.
        for t in tiles { t.settled = .null }
        settleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            for t in self?.tiles ?? [] { t.settled = t.frame ?? .null }
        }
        settleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func syncOverlays() {
        let specs = dividerSpecs(root, gap: tileGap)
        while dividers.count > specs.count { dividers.removeLast().close() }
        while dividers.count < specs.count {
            let p = makePanel(.zero)
            p.isOpaque = false
            p.backgroundColor = .clear
            let v = DividerView()
            v.mosaic = self
            p.contentView = v
            dividers.append(p)
        }
        for (p, s) in zip(dividers, specs) {
            (p.contentView as? DividerView)?.spec = s
            // Um pouco mais larga que o vão, para ser fácil de pegar.
            let grab = s.node.axis == .horizontal ? s.rect.insetBy(dx: -dividerOverlap, dy: 0)
                                                  : s.rect.insetBy(dx: 0, dy: -dividerOverlap)
            p.setFrame(flip(grab), display: true)
        }
        (backdrop.contentView as? BackdropView)?.emptyZones = root.leaves.filter { $0.tile == nil }
            .map { $0.frame.offsetBy(dx: -rect.minX, dy: -rect.minY) }
    }

    // MARK: Ações

    func equalize() {
        root.equalize()
        apply(force: true)
        onLayoutChanged?()
    }

    /// Começo de um ajuste manual: esquece os mínimos aprendidos e pausa a manutenção.
    func beginAdjust() {
        dragging = true
        for t in tiles { t.minSize = .zero }
    }

    /// Um passo de ajuste ao vivo. Se algum app não aceitou encolher tanto,
    /// guarda o mínimo dele e refaz o passo, para a divisória parar ali.
    func live(except: CGWindowID? = nil, _ move: () -> Void) {
        move()
        apply(live: true, except: except)
        var learned = false
        for leaf in root.leaves {
            for t in stack(leaf) where t.id != except {
                guard let f = t.frame else { continue }
                if f.width > leaf.frame.width + 2, f.width > t.minSize.width { t.minSize.width = f.width; learned = true }
                if f.height > leaf.frame.height + 2, f.height > t.minSize.height { t.minSize.height = f.height; learned = true }
            }
        }
        if learned {
            move()
            apply(live: true, except: except)
        }
    }

    /// O usuário está redimensionando a janela `windowID` pela borda dela (quadro atual `b`):
    /// a divisória daquela borda acompanha e as janelas vizinhas se ajustam, como no Split View.
    func followResize(of windowID: CGWindowID, bounds b: CGRect) {
        guard let leaf = leaf(of: windowID) else { return }
        live(except: windowID) {
            let f = leaf.frame
            if abs(b.maxX - f.maxX) > 1 { Node.moveBoundary(of: leaf, axis: .horizontal, trailing: true, to: b.maxX, gap: tileGap) }
            if abs(b.minX - f.minX) > 1 { Node.moveBoundary(of: leaf, axis: .horizontal, trailing: false, to: b.minX, gap: tileGap) }
            if abs(b.maxY - f.maxY) > 1 { Node.moveBoundary(of: leaf, axis: .vertical, trailing: true, to: b.maxY, gap: tileGap) }
            if abs(b.minY - f.minY) > 1 { Node.moveBoundary(of: leaf, axis: .vertical, trailing: false, to: b.minY, gap: tileGap) }
        }
    }

    func endResize() {
        dragging = false
        apply(force: true)
        fixOrdering()
        onLayoutChanged?()
    }

    func rotate() {
        let leaves = root.leaves
        let contents = leaves.map { ($0.tile, $0.under) }
        guard contents.count > 1 else { return }
        for (i, leaf) in leaves.enumerated() {
            (leaf.tile, leaf.under) = contents[(i + contents.count - 1) % contents.count]
        }
        apply(force: true)
    }

    func dissolve(restore: Bool) {
        settleWork?.cancel()
        backdrop.close()
        dividers.forEach { $0.close() }
        dividers = []
        if restore { for t in tiles { t.setFrame(t.original) } }
    }

    /// Tira a janela da zona dela. Zonas criadas por encaixe somem quando esvaziam;
    /// as do desenho escolhido ficam vazias, esperando outra janela.
    private func take(_ windowID: CGWindowID) {
        guard let leaf = leaf(of: windowID) else { return }
        if leaf.tile?.id == windowID {
            leaf.tile = leaf.under.isEmpty ? nil : leaf.under.removeFirst()
        } else {
            leaf.under.removeAll { $0.id == windowID }
        }
        collapseIfEmpty(leaf)
    }

    private func collapseIfEmpty(_ leaf: Node) {
        guard leaf.tile == nil, !leaf.fixed, let r = removeLeaf(leaf, from: root) else { return }
        root = r
    }

    /// Tira a janela do mosaico e reorganiza as que ficaram.
    func remove(windowID: CGWindowID) {
        take(windowID)
        if tiles.isEmpty { onEmpty?(); return }
        apply(force: true)
        fixOrdering()
    }

    // MARK: Encaixe por arrasto

    /// Onde a janela `dragged` se encaixaria se fosse solta no ponto `p`.
    func dropTarget(at p: CGPoint, dragged: CGWindowID) -> DropTarget? {
        guard rect.contains(p) else { return nil }
        let own = leaf(of: dragged)

        // Bordas da tela: a janela ocupa a lateral (ou o topo/base) inteira.
        let margin: CGFloat = 28
        let edges: [(Edge, CGFloat)] = [(.left, p.x - rect.minX), (.right, rect.maxX - p.x),
                                        (.top, p.y - rect.minY), (.bottom, rect.maxY - p.y)]
        if !root.isLeaf, let (edge, d) = edges.min(by: { $0.1 < $1.1 }), d < margin {
            return DropTarget(kind: .screenEdge(edge), preview: slice(rect, edge, rootInsertShare(root, edge: edge)))
        }

        guard let target = root.leaves.first(where: { $0.frame.insetBy(dx: -tileGap, dy: -tileGap).contains(p) })
        else { return nil }
        let f = target.frame
        let dx = (p.x - f.minX) / f.width, dy = (p.y - f.minY) / f.height
        // Miolo da zona: a janela entra nela. Perto de uma borda: divide a zona.
        if (0.2...0.8).contains(dx), (0.2...0.8).contains(dy) {
            if target === own, own?.tile?.id == dragged { return nil }
            return DropTarget(kind: .into(target), preview: f)
        }
        if target === own, stack(target).count < 2 { return nil }
        let near: [(Edge, CGFloat)] = [(.left, dx), (.right, 1 - dx), (.top, dy), (.bottom, 1 - dy)]
        let edge = near.min(by: { $0.1 < $1.1 })!.0
        return DropTarget(kind: .beside(target, edge), preview: slice(f, edge, 0.5))
    }

    /// Encaixa a janela no destino. Ela pode já ser deste mosaico (muda de lugar) ou vir de fora.
    func perform(_ drop: DropTarget, tile: Tile) {
        func newLeaf() -> Node {
            let n = Node()
            n.tile = tile
            return n
        }
        switch drop.kind {
        case .into(let target):
            if let own = leaf(of: tile.id), own !== target, own.tile === tile, let other = target.tile {
                // Duas zonas ocupadas: as janelas trocam de lugar.
                own.tile = other
                target.tile = tile
            } else {
                take(tile.id)
                if let covered = target.tile { target.under.insert(covered, at: 0) }
                target.tile = tile
            }
        case .beside(let target, let edge):
            take(tile.id)
            if root.leaves.contains(where: { $0 === target }) {
                root = insert(newLeaf(), beside: target, edge: edge, root: root)
            } else {
                root = insertAtRoot(newLeaf(), edge: edge, root: root)
            }
        case .screenEdge(let edge):
            take(tile.id)
            root = insertAtRoot(newLeaf(), edge: edge, root: root)
        }
        apply(force: true)
        fixOrdering()
    }

    // MARK: Manutenção

    /// Mantém o mosaico coerente: tira janelas fechadas, acompanha mudanças da
    /// tela (Dock, barra de menus) e devolve ao lugar janelas mexidas à mão.
    func reconcile(afterMouseUp: Bool) {
        guard !dragging else { return }
        guard let screen else { onEmpty?(); return }
        var changed = false

        for leaf in root.leaves {
            let before = stack(leaf).count
            leaf.under.removeAll { !$0.isAlive }
            if let t = leaf.tile, !t.isAlive {
                leaf.tile = leaf.under.isEmpty ? nil : leaf.under.removeFirst()
            }
            if stack(leaf).count != before { changed = true }
            collapseIfEmpty(leaf)
        }
        if tiles.isEmpty { onEmpty?(); return }

        let newRect = screen.tilingRect
        if newRect != rect {
            rect = newRect
            backdrop.setFrame(flip(rect), display: true)
            changed = true
        }

        if afterMouseUp {
            for t in tiles {
                guard !t.settled.isNull, let f = t.frame else { continue }
                if abs(f.minX - t.settled.minX) > 3 || abs(f.minY - t.settled.minY) > 3
                    || abs(f.width - t.settled.width) > 3 || abs(f.height - t.settled.height) > 3 {
                    changed = true
                }
            }
        }

        if changed { apply(force: true) }
        fixOrdering()
    }

    /// Mantém o fundo atrás e as divisórias à frente das janelas do mosaico,
    /// sem mexer na ordem das janelas dos outros apps.
    func fixOrdering() {
        let order = onScreenWindows().map { $0.id }
        let tileIDs = Set(tiles.map { $0.id })
        guard isSpaceActive(), let lowestIndex = order.lastIndex(where: { tileIDs.contains($0) }) else {
            // Nenhuma janela do mosaico à vista (outra área de trabalho, apps ocultos):
            // o fundo e as divisórias somem junto e voltam quando as janelas voltarem.
            if backdrop.isVisible { backdrop.orderOut(nil) }
            for d in dividers where d.isVisible { d.orderOut(nil) }
            return
        }

        guard let topIndex = order.firstIndex(where: { tileIDs.contains($0) }) else { return }
        // Fundo logo atrás da janela mais ao fundo; divisórias logo à frente da janela
        // mais à frente, para o clique cair nelas e não na borda das janelas.
        let dividerIDs = Set(dividers.map { CGWindowID($0.windowNumber) })
        let above = order[..<topIndex].suffix(dividerIDs.count)
        let backdropOK = backdrop.isVisible && lowestIndex + 1 < order.count
            && order[lowestIndex + 1] == CGWindowID(backdrop.windowNumber)
        if backdropOK, dividers.allSatisfy({ $0.isVisible }), Set(above) == dividerIDs { return }
        if !backdropOK { backdrop.order(.below, relativeTo: Int(order[lowestIndex])) }
        for d in dividers { d.order(.above, relativeTo: Int(order[topIndex])) }
    }
}

// MARK: - Arrastar janelas para as zonas

/// Demarcação das zonas enquanto uma janela é arrastada, com o destino em azul.
final class ZonesOverlayView: NSView {
    var zones: [CGRect] = [] { didSet { needsDisplay = true } }
    var target: CGRect? { didSet { if target != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        for z in zones {
            let path = NSBezierPath(roundedRect: z.insetBy(dx: 5, dy: 5), xRadius: 12, yRadius: 12)
            NSColor(white: 1, alpha: 0.10).setFill()
            path.fill()
            NSColor(white: 1, alpha: 0.75).setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        if let t = target {
            let path = NSBezierPath(roundedRect: t.insetBy(dx: 5, dy: 5), xRadius: 12, yRadius: 12)
            NSColor.systemBlue.withAlphaComponent(0.38).setFill()
            path.fill()
            NSColor.systemBlue.setStroke()
            path.lineWidth = 3
            path.stroke()
        }
    }
}

/// Acompanha o arrasto de qualquer janela e a encaixa no mosaico ao soltar.
final class DragController {
    private let mosaics: () -> [Mosaic]
    private var window: ScreenWindow?
    private var moving = false
    /// Mosaico cuja janela está sendo redimensionada pela borda.
    private var resizing: Mosaic?
    private var lastCheck: TimeInterval = 0
    private let overlay: OverlayPanel
    private let overlayView = ZonesOverlayView()

    init(mosaics: @escaping () -> [Mosaic]) {
        self.mosaics = mosaics
        overlay = makePanel(.zero)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.level = .floating
        overlay.ignoresMouseEvents = true
        overlay.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        overlay.contentView = overlayView
    }

    func mouseDown() {
        moving = false
        window = nil
        guard !mosaics().isEmpty else { return }
        // A janela normal mais à frente sob o mouse; as nossas (divisórias, fundo) não contam.
        let p = mouseAX
        guard let top = onScreenWindows().first(where: { $0.bounds.contains(p) }), top.pid != getpid() else { return }
        window = top
    }

    func mouseDragged() {
        guard let w = window else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastCheck > 0.03 else { return }
        lastCheck = now
        if let m = resizing {
            if let b = windowBounds(w.id) { m.followResize(of: w.id, bounds: b) }
            return
        }
        if !moving {
            guard let b = windowBounds(w.id) else { return }
            let sameSize = abs(b.width - w.bounds.width) < 3 && abs(b.height - w.bounds.height) < 3
            if !sameSize {
                // Mudou de tamanho: o usuário puxou a borda de uma janela do mosaico.
                guard let m = mosaics().first(where: { $0.tile(w.id) != nil }) else { window = nil; return }
                resizing = m
                m.beginAdjust()
                m.followResize(of: w.id, bounds: b)
                return
            }
            // Só conta como arrasto de janela se ela mudou de posição sem mudar de tamanho.
            guard abs(b.minX - w.bounds.minX) > 6 || abs(b.minY - w.bounds.minY) > 6 else { return }
            moving = true
        }
        guard let (mosaic, drop) = hover(for: w) else { overlay.orderOut(nil); return }
        let origin = mosaic.rect.origin
        overlayView.zones = mosaic.zoneFrames.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        overlayView.target = drop?.preview.offsetBy(dx: -origin.x, dy: -origin.y)
        overlay.setFrame(flip(mosaic.rect), display: true)
        overlay.orderFrontRegardless()
    }

    func mouseUp() {
        overlay.orderOut(nil)
        if let m = resizing {
            resizing = nil
            window = nil
            // Espera o app terminar o próprio redimensionamento antes de alinhar tudo.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { m.endResize() }
            return
        }
        guard let w = window, moving else { window = nil; return }
        window = nil
        moving = false
        let hit = hover(for: w)
        let p = mouseAX
        // Espera o app dono da janela terminar o próprio arrasto.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [mosaics] in
            let source = mosaics().first { $0.tile(w.id) != nil }
            if let (mosaic, drop) = hit, let drop {
                guard let tile = source?.tile(w.id) ?? makeTile(for: w) else { return }
                if let source, source !== mosaic { source.remove(windowID: w.id) }
                mosaic.perform(drop, tile: tile)
            } else if let source {
                // Solta fora do mosaico: a janela sai. Solta sem destino: volta ao lugar.
                if source.rect.contains(p) { source.apply(force: true) } else { source.remove(windowID: w.id) }
            }
        }
    }

    /// O mosaico sob o mouse e, se houver, onde a janela se encaixaria nele.
    private func hover(for w: ScreenWindow) -> (Mosaic, DropTarget?)? {
        let p = mouseAX
        guard let m = mosaics().first(where: { $0.isOnActiveSpace && $0.rect.contains(p) }) else { return nil }
        return (m, m.dropTarget(at: p, dragged: w.id))
    }
}
