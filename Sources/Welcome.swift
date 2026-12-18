import AppKit
import ApplicationServices
import ServiceManagement

/// Tela de boas-vindas: mostra o que falta configurar e deixa escolher o primeiro desenho.
final class WelcomeController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var timer: Timer?
    private var rows: [(icon: NSImageView, button: NSButton, done: () -> Bool, doneTitle: String, todoTitle: String)] = []
    private let onPick: (Int) -> Void

    init(onPick: @escaping (Int) -> Void) {
        self.onPick = onPick
    }

    func show() {
        if window == nil { build() }
        refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: text)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = color
        l.isSelectable = false
        return l
    }

    private func build() {
        let width: CGFloat = 520, pad: CGFloat = 32
        let content = NSView()
        var y: CGFloat = 28  // de cima para baixo; a view é invertida no fim

        var placed: [(NSView, NSRect)] = []
        func place(_ v: NSView, x: CGFloat, w: CGFloat, h: CGFloat, advance: CGFloat? = nil) {
            placed.append((v, NSRect(x: x, y: y, width: w, height: h)))
            y += advance ?? h
        }

        let icon = NSImageView(image: NSApp.applicationIconImage)
        place(icon, x: (width - 84) / 2, w: 84, h: 84, advance: 92)
        let title = label("Bem-vindo ao Mosaico", size: 24, weight: .bold)
        title.alignment = .center
        place(title, x: pad, w: width - pad * 2, h: 30, advance: 34)
        let sub = label("Várias janelas lado a lado ou empilhadas, com divisórias para ajustar, como uma tela cheia sem limite de dois apps.",
                        size: 13, color: .secondaryLabelColor)
        sub.alignment = .center
        place(sub, x: pad + 10, w: width - pad * 2 - 20, h: 36, advance: 52)

        func row(_ titleText: String, _ desc: String, todo: String, doneTitle: String,
                 done: @escaping () -> Bool, action: Selector) {
            let status = NSImageView()
            status.imageScaling = .scaleProportionallyUpOrDown
            let t = label(titleText, size: 13, weight: .semibold)
            let d = label(desc, size: 12, color: .secondaryLabelColor)
            let b = NSButton(title: todo, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .regular
            let top = y
            placed.append((status, NSRect(x: pad, y: top + 4, width: 22, height: 22)))
            placed.append((t, NSRect(x: pad + 34, y: top, width: 270, height: 18)))
            placed.append((d, NSRect(x: pad + 34, y: top + 19, width: 270, height: 32)))
            placed.append((b, NSRect(x: width - pad - 150, y: top + 6, width: 150, height: 28)))
            rows.append((status, b, done, doneTitle, todo))
            y += 62
        }
        row("Permitir Acessibilidade", "É o que deixa o Mosaico mover e redimensionar as janelas.",
            todo: "Abrir Ajustes", doneTitle: "Permitido", done: { AXIsProcessTrusted() }, action: #selector(openAccessibility))
        row("Desligar o Stage Manager", "Ele reorganiza as janelas sozinho e não convive com o Mosaico.",
            todo: "Desligar", doneTitle: "Desligado", done: { !stageManagerEnabled }, action: #selector(turnOffStageManager))
        row("Abrir ao ligar o Mac", "O Mosaico fica na barra de menus, pronto para usar.",
            todo: "Ativar", doneTitle: "Ativado", done: { SMAppService.mainApp.status == .enabled }, action: #selector(enableLogin))

        y += 6
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 12
        box.borderColor = .separatorColor
        box.fillColor = NSColor.labelColor.withAlphaComponent(0.04)
        box.titlePosition = .noTitle
        let picker = makeLayoutPicker { [weak self] i in
            self?.window?.close()
            self?.onPick(i)
        }
        let boxH = picker.frame.height + 16
        placed.append((box, NSRect(x: pad, y: y, width: width - pad * 2, height: boxH)))
        placed.append((picker, NSRect(x: (width - picker.frame.width) / 2, y: y + 8, width: picker.frame.width, height: picker.frame.height)))
        y += boxH + 14

        let tips = label("Depois de escolher um desenho: arraste outras janelas para as zonas, puxe as divisórias para ajustar e use o ícone na barra de menus para trocar de desenho.",
                         size: 12, color: .secondaryLabelColor)
        tips.alignment = .center
        place(tips, x: pad, w: width - pad * 2, h: 48, advance: 56)

        let close = NSButton(title: "Começar", target: self, action: #selector(closeWindow))
        close.bezelStyle = .rounded
        close.controlSize = .large
        close.keyEquivalent = "\r"
        place(close, x: (width - 140) / 2, w: 140, h: 32, advance: 32)
        let height = y + 24

        content.frame = NSRect(x: 0, y: 0, width: width, height: height)
        for (v, r) in placed {
            v.frame = NSRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height)
            content.addSubview(v)
        }

        let w = NSWindow(contentRect: content.frame, styleMask: [.titled, .closable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.contentView = content
        w.delegate = self
        window = w
    }

    private func refresh() {
        for r in rows {
            let ok = r.done()
            r.icon.image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "circle", accessibilityDescription: ok ? "Feito" : "Pendente")
            r.icon.contentTintColor = ok ? .systemGreen : .tertiaryLabelColor
            r.button.title = ok ? r.doneTitle : r.todoTitle
            r.button.isEnabled = !ok
        }
    }

    @objc private func openAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func turnOffStageManager() {
        disableStageManager()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in self?.refresh() }
    }

    @objc private func enableLogin() {
        try? SMAppService.mainApp.register()
        refresh()
    }

    @objc private func closeWindow() { window?.close() }

    /// Para gerar a imagem da tela de boas-vindas.
    func snapshot() -> Data? {
        if window == nil { build() }
        refresh()
        guard let v = window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        NSColor.windowBackgroundColor.setFill()
        v.cacheDisplay(in: v.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Mover para Aplicativos

/// Fora da pasta Aplicativos o app não consegue se atualizar sozinho; oferece a mudança.
func offerMoveToApplications() {
    let path = Bundle.main.bundlePath
    guard !path.hasPrefix("/Applications/"), path.hasSuffix(".app") else { return }
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    a.messageText = "Mover o Mosaico para a pasta Aplicativos?"
    a.informativeText = "É de lá que ele abre junto com o Mac e recebe as atualizações."
    a.addButton(withTitle: "Mover para Aplicativos")
    a.addButton(withTitle: "Agora não")
    guard a.runModal() == .alertFirstButtonReturn else { return }
    let fm = FileManager.default
    let dest = URL(fileURLWithPath: "/Applications/Mosaico.app")
    do {
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: Bundle.main.bundleURL, to: dest)
    } catch {
        let e = NSAlert()
        e.messageText = "Não foi possível mover o Mosaico"
        e.informativeText = "Arraste o Mosaico para a pasta Aplicativos pelo Finder. (\(error.localizedDescription))"
        e.runModal()
        return
    }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", dest.path]
    try? p.run()
    exit(0)
}

// MARK: - Ilustrações para a página do projeto

/// Desenha uma cena do mosaico com janelas de exemplo. `dragging`: mostra a demarcação das zonas.
func renderDemoScene(dragging: Bool) -> Data? {
    let size = NSSize(width: 1600, height: 1000)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    // Origem em cima, como o resto do layout.
    ctx.cgContext.translateBy(x: 0, y: size.height)
    ctx.cgContext.scaleBy(x: 1, y: -1)

    NSColor.black.setFill()
    NSRect(origin: .zero, size: size).fill()
    let root = presets[3].build()
    root.ratios = [0.58, 0.42]
    root.layout(in: NSRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10), gap: 12)

    let tints: [NSColor] = [NSColor(red: 0.30, green: 0.62, blue: 1.0, alpha: 1),
                            NSColor(red: 0.62, green: 0.52, blue: 1.0, alpha: 1),
                            NSColor(red: 0.36, green: 0.86, blue: 0.78, alpha: 1)]
    func window(_ r: NSRect, tint: NSColor, alpha: CGFloat = 1) {
        let body = NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14)
        NSColor(white: 0.13, alpha: alpha).setFill()
        body.fill()
        NSGraphicsContext.saveGraphicsState()
        body.addClip()
        NSColor(white: 0.19, alpha: alpha).setFill()
        NSRect(x: r.minX, y: r.minY, width: r.width, height: 44).fill()
        for (i, c) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
            c.withAlphaComponent(alpha).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.minX + 18 + CGFloat(i) * 22, y: r.minY + 15, width: 14, height: 14)).fill()
        }
        // Conteúdo de exemplo: um bloco colorido e linhas de texto.
        tint.withAlphaComponent(0.85 * alpha).setFill()
        NSBezierPath(roundedRect: NSRect(x: r.minX + 28, y: r.minY + 72, width: r.width - 56, height: min(160, r.height * 0.3)),
                     xRadius: 10, yRadius: 10).fill()
        var ly = r.minY + 72 + min(160, r.height * 0.3) + 28
        var k = 0
        while ly < r.maxY - 30 {
            NSColor(white: 1, alpha: 0.14 * alpha).setFill()
            let w = (r.width - 56) * [0.92, 0.78, 0.86, 0.6][k % 4]
            NSBezierPath(roundedRect: NSRect(x: r.minX + 28, y: ly, width: w, height: 12), xRadius: 6, yRadius: 6).fill()
            ly += 30
            k += 1
        }
        NSGraphicsContext.restoreGraphicsState()
    }
    for (leaf, tint) in zip(root.leaves, tints) { window(leaf.frame, tint: tint) }
    for s in dividerSpecs(root, gap: 12) {
        let vertical = s.node.axis == .vertical
        let pill = vertical ? NSRect(x: s.rect.midX - 22, y: s.rect.midY - 2.5, width: 44, height: 5)
                            : NSRect(x: s.rect.midX - 2.5, y: s.rect.midY - 22, width: 5, height: 44)
        NSColor(white: 1, alpha: 0.55).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 2.5, yRadius: 2.5).fill()
    }
    if dragging {
        for leaf in root.leaves {
            let p = NSBezierPath(roundedRect: leaf.frame.insetBy(dx: 5, dy: 5), xRadius: 14, yRadius: 14)
            NSColor(white: 1, alpha: 0.10).setFill()
            p.fill()
            NSColor(white: 1, alpha: 0.75).setStroke()
            p.lineWidth = 3
            p.stroke()
        }
        // Destino: metade de baixo da janela grande.
        let f = root.leaves[0].frame
        let target = NSRect(x: f.minX, y: f.midY, width: f.width, height: f.height / 2).insetBy(dx: 5, dy: 5)
        let tp = NSBezierPath(roundedRect: target, xRadius: 14, yRadius: 14)
        NSColor.systemBlue.withAlphaComponent(0.40).setFill()
        tp.fill()
        NSColor.systemBlue.setStroke()
        tp.lineWidth = 4
        tp.stroke()
        // A janela sendo arrastada.
        window(NSRect(x: f.minX + 170, y: f.midY + 30, width: 560, height: 360),
               tint: NSColor(red: 1.0, green: 0.62, blue: 0.30, alpha: 1), alpha: 0.92)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}
