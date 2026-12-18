import AppKit

/// Espaço entre as janelas, onde fica a divisória.
let tileGap: CGFloat = 8
/// Menor largura/altura que uma janela pode ter ao arrastar a divisória.
let minTileLength: CGFloat = 160

enum Axis {
    case horizontal  // filhos lado a lado
    case vertical    // filhos um em cima do outro
}

/// Árvore de divisões. Folha = uma janela. As coordenadas têm origem no canto
/// superior esquerdo (as mesmas da API de Acessibilidade).
final class Node {
    var axis: Axis
    var children: [Node]
    var ratios: [CGFloat]
    var frame: CGRect = .zero
    weak var parent: Node?
    /// Janela visível desta zona.
    var tile: Tile?
    /// Janelas empilhadas atrás da visível, na mesma zona.
    var under: [Tile] = []
    /// Zona do desenho escolhido: continua existindo mesmo vazia.
    var fixed = false

    init(_ axis: Axis = .horizontal, _ children: [Node] = []) {
        self.axis = axis
        self.children = children
        self.ratios = children.map { _ in 1 / CGFloat(max(children.count, 1)) }
        for c in children { c.parent = self }
    }

    var isLeaf: Bool { children.isEmpty }

    var leaves: [Node] {
        isLeaf ? [self] : children.flatMap { $0.leaves }
    }

    func layout(in rect: CGRect, gap: CGFloat) {
        frame = rect
        guard !isLeaf else { return }
        let horizontal = axis == .horizontal
        let total = (horizontal ? rect.width : rect.height) - gap * CGFloat(children.count - 1)
        let end = horizontal ? rect.maxX : rect.maxY
        var pos = horizontal ? rect.minX : rect.minY
        for (i, child) in children.enumerated() {
            let length = i == children.count - 1 ? end - pos : (total * ratios[i]).rounded()
            let r = horizontal
                ? CGRect(x: pos, y: rect.minY, width: length, height: rect.height)
                : CGRect(x: rect.minX, y: pos, width: rect.width, height: length)
            child.layout(in: r, gap: gap)
            pos += length + gap
        }
    }

    func equalize() {
        ratios = children.map { _ in 1 / CGFloat(children.count) }
        for c in children { c.equalize() }
    }

    /// Comprimento disponível para os filhos, sem contar as divisórias.
    func usableLength(gap: CGFloat) -> CGFloat {
        (axis == .horizontal ? frame.width : frame.height) - gap * CGFloat(children.count - 1)
    }

    /// Menor comprimento que este trecho aceita no eixo dado, contando o mínimo de cada app.
    func minLength(_ along: Axis, gap: CGFloat) -> CGFloat {
        if isLeaf {
            let stack = (tile.map { [$0] } ?? []) + under
            let learned = stack.map { along == .horizontal ? $0.minSize.width : $0.minSize.height }.max() ?? 0
            return max(minTileLength, learned)
        }
        let parts = children.map { $0.minLength(along, gap: gap) }
        return axis == along ? parts.reduce(0, +) + gap * CGFloat(children.count - 1) : (parts.max() ?? 0)
    }

    /// Define a proporção do filho `d`, tirando do (ou dando ao) filho `d + 1`, sem passar dos mínimos.
    func setBoundary(_ d: Int, firstRatio wanted: CGFloat, gap: CGFloat) {
        let total = usableLength(gap: gap)
        guard total > 0 else { return }
        let sum = ratios[d] + ratios[d + 1]
        var lo = children[d].minLength(axis, gap: gap) / total
        var hi = sum - children[d + 1].minLength(axis, gap: gap) / total
        if lo > hi {
            // Não cabem os dois mínimos: fica no meio-termo.
            let mid = max(sum * 0.1, min(sum * 0.9, (lo + hi) / 2))
            lo = mid
            hi = mid
        }
        ratios[d] = max(lo, min(hi, wanted))
        ratios[d + 1] = sum - ratios[d]
    }

    /// Move a divisória entre os filhos `index` e `index + 1`.
    func moveDivider(_ index: Int, from start: (CGFloat, CGFloat), by delta: CGFloat, gap: CGFloat) {
        let total = usableLength(gap: gap)
        guard total > 0 else { return }
        setBoundary(index, firstRatio: start.0 + delta / total, gap: gap)
    }
}

extension Node {
    /// Formato da árvore, sem as proporções. Ex.: "H(L,V(L,L))".
    var shape: String {
        isLeaf ? "L" : (axis == .horizontal ? "H" : "V") + "(" + children.map { $0.shape }.joined(separator: ",") + ")"
    }

    /// Todas as divisões, em ordem fixa.
    var splits: [Node] { isLeaf ? [] : [self] + children.flatMap { $0.splits } }

    var savedRatios: [[Double]] { splits.map { $0.ratios.map { Double($0) } } }

    /// Aplica proporções salvas, se forem do mesmo formato.
    func restoreRatios(_ saved: [[Double]]) {
        let nodes = splits
        guard saved.count == nodes.count,
              zip(nodes, saved).allSatisfy({ n, r in
                  r.count == n.children.count && abs(r.reduce(0, +) - 1) < 0.01 && r.allSatisfy { $0 > 0.02 }
              }) else { return }
        for (n, r) in zip(nodes, saved) { n.ratios = r.map { CGFloat($0) } }
    }

    /// Leva a divisória encostada numa borda da folha `leaf` até a posição `pos`.
    /// `trailing`: borda direita/de baixo. Devolve false se a borda dá para a beira da tela.
    @discardableResult
    static func moveBoundary(of leaf: Node, axis: Axis, trailing: Bool, to pos: CGFloat, gap: CGFloat) -> Bool {
        var child = leaf
        while let p = child.parent {
            if p.axis == axis, let i = p.children.firstIndex(where: { $0 === child }) {
                let d = trailing ? i : i - 1
                if d >= 0, d < p.children.count - 1 {
                    let first = p.children[d].frame
                    let start = axis == .horizontal ? first.minX : first.minY
                    let total = p.usableLength(gap: gap)
                    guard total > 0 else { return false }
                    let length = (trailing ? pos : pos - gap) - start
                    p.setBoundary(d, firstRatio: length / total, gap: gap)
                    return true
                }
            }
            child = p
        }
        return false
    }
}

struct DividerSpec {
    let node: Node
    let index: Int
    let rect: CGRect
}

func dividerSpecs(_ node: Node, gap: CGFloat) -> [DividerSpec] {
    guard !node.isLeaf else { return [] }
    var out: [DividerSpec] = []
    for i in 0..<(node.children.count - 1) {
        let a = node.children[i].frame
        let rect = node.axis == .horizontal
            ? CGRect(x: a.maxX, y: node.frame.minY, width: gap, height: node.frame.height)
            : CGRect(x: node.frame.minX, y: a.maxY, width: node.frame.width, height: gap)
        out.append(DividerSpec(node: node, index: i, rect: rect))
    }
    for c in node.children { out += dividerSpecs(c, gap: gap) }
    return out
}

enum Edge {
    case left, right, top, bottom
    var axis: Axis { self == .left || self == .right ? .horizontal : .vertical }
    var isBefore: Bool { self == .left || self == .top }
}

/// Encaixa `new` ao lado da folha `leaf`, na borda indicada. Devolve a nova raiz.
func insert(_ new: Node, beside leaf: Node, edge: Edge, root: Node) -> Node {
    if let p = leaf.parent, let i = p.children.firstIndex(where: { $0 === leaf }) {
        if p.axis == edge.axis {
            let half = p.ratios[i] / 2
            p.ratios[i] = half
            let at = edge.isBefore ? i : i + 1
            p.children.insert(new, at: at)
            p.ratios.insert(half, at: at)
            new.parent = p
        } else {
            let split = Node(edge.axis, edge.isBefore ? [new, leaf] : [leaf, new])
            p.children[i] = split
            split.parent = p
        }
        return root
    }
    return Node(edge.axis, edge.isBefore ? [new, leaf] : [leaf, new])
}

/// Encaixa `new` numa borda da tela inteira. Devolve a nova raiz.
func insertAtRoot(_ new: Node, edge: Edge, root: Node) -> Node {
    guard !root.isLeaf, root.axis == edge.axis else {
        return Node(edge.axis, edge.isBefore ? [new, root] : [root, new])
    }
    let share = rootInsertShare(root, edge: edge)
    root.ratios = root.ratios.map { $0 * (1 - share) }
    let at = edge.isBefore ? 0 : root.children.count
    root.children.insert(new, at: at)
    root.ratios.insert(share, at: at)
    new.parent = root
    return root
}

/// Fração da tela que uma janela nova ocupa ao entrar por uma borda da tela.
func rootInsertShare(_ root: Node, edge: Edge) -> CGFloat {
    !root.isLeaf && root.axis == edge.axis ? 1 / CGFloat(root.children.count + 1) : 0.5
}

/// Remove a folha `index` e devolve a nova raiz (nil se era a única).
func removeLeaf(at index: Int, from root: Node) -> Node? {
    removeLeaf(root.leaves[index], from: root)
}

func removeLeaf(_ leaf: Node, from root: Node) -> Node? {
    guard let p = leaf.parent, let i = p.children.firstIndex(where: { $0 === leaf }) else { return nil }
    p.children.remove(at: i)
    p.ratios.remove(at: i)
    let sum = p.ratios.reduce(0, +)
    p.ratios = p.ratios.map { $0 / sum }
    guard p.children.count == 1 else { return root }
    let only = p.children[0]
    if let gp = p.parent, let j = gp.children.firstIndex(where: { $0 === p }) {
        gp.children[j] = only
        only.parent = gp
        return root
    }
    only.parent = nil
    return only
}

// MARK: - Modelos

struct Preset {
    let title: String
    let build: () -> Node
    /// Vazio nos desenhos que vêm com o app; "c.<id>" nos criados pelo usuário.
    var key: String = ""
}

private func leaf() -> Node { Node() }
private func cols(_ n: Int) -> Node { Node(.horizontal, (0..<n).map { _ in leaf() }) }
private func rows(_ n: Int) -> Node { Node(.vertical, (0..<n).map { _ in leaf() }) }

let presets: [Preset] = [
    Preset(title: "1 janela na tela inteira") { leaf() },
    Preset(title: "2 lado a lado") { cols(2) },
    Preset(title: "2 uma em cima da outra") { rows(2) },
    Preset(title: "1 grande + 2 empilhadas à direita") { Node(.horizontal, [leaf(), rows(2)]) },
    Preset(title: "2 empilhadas + 1 grande à direita") { Node(.horizontal, [rows(2), leaf()]) },
    Preset(title: "3 lado a lado") { cols(3) },
    Preset(title: "1 grande em cima + 2 embaixo") { Node(.vertical, [leaf(), cols(2)]) },
    Preset(title: "2 em cima + 1 grande embaixo") { Node(.vertical, [cols(2), leaf()]) },
    Preset(title: "3 uma em cima da outra") { rows(3) },
    Preset(title: "4 lado a lado") { cols(4) },
    Preset(title: "Grade 2 × 2") { Node(.vertical, [cols(2), cols(2)]) },
    Preset(title: "Grade 3 × 2") { Node(.vertical, [cols(3), cols(3)]) },
]

func thumbnail(_ root: Node, size: NSSize = NSSize(width: 26, height: 17)) -> NSImage {
    let img = NSImage(size: size, flipped: true) { r in
        root.layout(in: r.insetBy(dx: 1, dy: 1), gap: 2)
        NSColor.black.setFill()
        for l in root.leaves {
            NSBezierPath(roundedRect: l.frame, xRadius: 1.5, yRadius: 1.5).fill()
        }
        return true
    }
    img.isTemplate = true
    return img
}

// MARK: - Autoteste do motor de layout

func runSelfTest() -> Bool {
    var ok = true
    func check(_ cond: Bool, _ msg: String) {
        if !cond { ok = false; print("FALHOU: \(msg)") }
    }
    let rect = CGRect(x: 100, y: 50, width: 1717, height: 911)
    check(Node.decode(["a": "H", "r": [0.5, 0.6], "c": [[:], [:]]]) == nil, "desenho com proporções inválidas foi aceito")
    check(Node.decode(["a": "H", "r": [1.0], "c": [[:]]]) == nil, "desenho com uma zona só numa divisão foi aceito")
    for p in presets {
        // Salvar e reabrir um desenho devolve o mesmo formato e as mesmas proporções.
        let original = p.build()
        if let first = original.splits.first { first.ratios[0] += 0.1; first.ratios[1] -= 0.1 }
        let copy = Node.decode(original.encoded)
        check(copy?.shape == original.shape && copy?.savedRatios == original.savedRatios, "\(p.title): não reabre igual")
    }
    for p in presets {
        let root = p.build()
        root.layout(in: rect, gap: tileGap)
        let leaves = root.leaves
        let specs = dividerSpecs(root, gap: tileGap)
        let area = leaves.reduce(0) { $0 + $1.frame.width * $1.frame.height }
            + specs.reduce(0) { $0 + $1.rect.width * $1.rect.height }
        // Em grades, as divisórias se cruzam; só exigimos cobertura sem sobras.
        check(area >= rect.width * rect.height - 0.5, "\(p.title): área não cobre a tela")
        for (i, a) in leaves.enumerated() {
            check(rect.contains(a.frame), "\(p.title): folha fora da tela")
            for b in leaves[(i + 1)...] {
                check(!a.frame.intersects(b.frame), "\(p.title): folhas sobrepostas")
            }
            for s in specs {
                check(!a.frame.intersects(s.rect), "\(p.title): divisória sobre janela")
            }
        }
        // Arrastar a primeira divisória até o limite respeita o tamanho mínimo.
        if let s = specs.first {
            let start = (s.node.ratios[s.index], s.node.ratios[s.index + 1])
            s.node.moveDivider(s.index, from: start, by: -99999, gap: tileGap)
            root.layout(in: rect, gap: tileGap)
            let f = s.node.children[s.index].frame
            let len = s.node.axis == .horizontal ? f.width : f.height
            check(abs(len - minTileLength) <= 1, "\(p.title): mínimo não respeitado (\(len))")
            check(abs(s.node.ratios.reduce(0, +) - 1) < 0.0001, "\(p.title): proporções não somam 1")
        }
        // Remover folhas até sobrar uma mantém a árvore válida.
        var r: Node? = p.build()
        var count = r!.leaves.count
        while let cur = r, count > 1 {
            r = removeLeaf(at: count - 1, from: cur)
            count -= 1
            check(r?.leaves.count == count, "\(p.title): remoção de folha")
            r?.layout(in: rect, gap: tileGap)
            check(r?.leaves.allSatisfy { $0.frame.width > 0 && $0.frame.height > 0 } ?? false,
                  "\(p.title): folha vazia após remoção")
        }
        r?.layout(in: rect, gap: tileGap)
        check(r?.isLeaf == true && r?.frame == rect, "\(p.title): última folha não ocupa a tela")

        // Encaixar janelas novas em cada borda mantém tudo dentro da tela e sem sobreposição.
        var grown = p.build()
        for edge in [Edge.left, .bottom, .right, .top] {
            grown = insert(Node(), beside: grown.leaves[0], edge: edge, root: grown)
            grown = insertAtRoot(Node(), edge: edge, root: grown)
            grown.layout(in: rect, gap: tileGap)
            let ls = grown.leaves
            for (i, a) in ls.enumerated() {
                check(rect.contains(a.frame) && a.frame.width > 0 && a.frame.height > 0, "\(p.title): encaixe fora da tela")
                check(a.isLeaf && (a.parent != nil || ls.count == 1), "\(p.title): encaixe quebrou a árvore")
                for b in ls[(i + 1)...] { check(!a.frame.intersects(b.frame), "\(p.title): encaixe sobreposto") }
            }
            func sums(_ n: Node) -> Bool {
                n.isLeaf || (abs(n.ratios.reduce(0, +) - 1) < 0.0001 && n.children.allSatisfy { $0.parent === n && sums($0) })
            }
            check(sums(grown), "\(p.title): proporções ou pais inválidos após encaixe")
        }
        check(grown.leaves.count == p.build().leaves.count + 8, "\(p.title): contagem após encaixes")
    }
    print(ok ? "Autoteste OK (\(presets.count) modelos)" : "Autoteste com falhas")
    return ok
}
