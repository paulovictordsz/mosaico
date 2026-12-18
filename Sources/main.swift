import AppKit
import ApplicationServices
import Carbon.HIToolbox
import ServiceManagement

// MARK: - Atalhos globais (⌃⌥⌘ + tecla)

private var hotKeyActions: [UInt32: () -> Void] = [:]

private func installHotKeyHandler() {
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
        var hk = EventHotKeyID()
        GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
        let id = hk.id
        DispatchQueue.main.async { hotKeyActions[id]?() }
        return noErr
    }, 1, &spec, nil, nil)
}

private func addHotKey(_ keyCode: Int, _ action: @escaping () -> Void) {
    let id = UInt32(hotKeyActions.count + 1)
    hotKeyActions[id] = action
    var ref: EventHotKeyRef?
    RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | optionKey | cmdKey),
                        EventHotKeyID(signature: OSType(0x4D4F_5343), id: id),
                        GetApplicationEventTarget(), 0, &ref)
}

// MARK: - App

/// Cada área de trabalho de cada tela tem o seu próprio mosaico.
struct MosaicKey: Hashable {
    let display: CGDirectDisplayID
    let space: UInt64
    static func current(_ display: CGDirectDisplayID) -> MosaicKey {
        MosaicKey(display: display, space: currentSpace(of: display))
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var mosaics: [MosaicKey: Mosaic] = [:]
    private var permissionItem: NSMenuItem!
    private var barsItem: NSMenuItem!
    private var loginItem: NSMenuItem!
    private var updateItem: NSMenuItem!
    private var checkItem: NSMenuItem!
    private var pickerItem: NSMenuItem!
    private lazy var editor = EditorController { [weak self] in self?.rebuildPicker() }
    private let updater = Updater()
    private lazy var welcome = WelcomeController { [weak self] i in self?.applyPreset(i) }
    private var dragController: DragController?
    private var layoutActionItems: [NSMenuItem] = []
    private let shortcutMask: NSEvent.ModifierFlags = [.control, .option, .command]

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        refreshStatusIcon()
        updater.onChange = { [weak self] in self?.refreshStatusIcon() }
        updater.start()
        statusItem.button?.toolTip = "Mosaico"
        statusItem.menu = buildMenu()

        allowCursorInBackground()
        installHotKeyHandler()
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                      kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        for (i, key) in digits.enumerated() where i < presets.count {
            addHotKey(key) { [weak self] in self?.applyPreset(i) }
        }
        addHotKey(kVK_ANSI_R) { [weak self] in self?.currentMosaic?.rotate() }
        addHotKey(kVK_ANSI_E) { [weak self] in self?.currentMosaic?.equalize() }
        addHotKey(kVK_ANSI_0) { [weak self] in self?.undoCurrent() }

        let drag = DragController { [weak self] in Array((self?.mosaics ?? [:]).values) }
        dragController = drag
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { _ in drag.mouseDown() }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { _ in drag.mouseDragged() }
        NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            drag.mouseUp()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self?.reconcileAll(afterMouseUp: true) }
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.reconcileAll(afterMouseUp: false)
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            for delay in [0.0, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.reconcileAll(afterMouseUp: false) }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.reconcileAll(afterMouseUp: false) }
        }

        // Dock ou barra de menus mudaram (ligar, desligar, ocultar): ajusta o mosaico na hora.
        let screenChanged: (Notification) -> Void = { [weak self] _ in
            for delay in [0.2, 0.7, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.reconcileAll(afterMouseUp: false) }
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.dock.prefchanged"), object: nil, queue: .main, using: screenChanged)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main, using: screenChanged)

        if ProcessInfo.processInfo.environment["MOSAICO_DEBUG"] != nil {
            // Diagnóstico: não pede permissão nem mexe em janelas do usuário.
            if let pid = ProcessInfo.processInfo.environment["MOSAICO_TEST_PID"].flatMap({ pid_t($0) }) {
                runIntegrationTest(pid: pid)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                let w = self?.statusItem.button?.window
                print("icone visivel:", w?.isVisible ?? false, "quadro:", w?.frame ?? .zero)
                print("itens do menu:", self?.statusItem.menu?.items.count ?? 0)
                print("acessibilidade:", AXIsProcessTrusted())
                print("stage manager:", stageManagerEnabled)
                print("telas:", NSScreen.screens.map { "\($0.displayID) \($0.tilingRect) area \(currentSpace(of: $0.displayID))" })
                exit(0)
            }
            return
        }
        offerMoveToApplications()
        registerLoginItemOnce()
        // Primeira vez, ou sem permissão: mostra a tela de boas-vindas com o que falta.
        if !UserDefaults.standard.bool(forKey: "welcomed") || !AXIsProcessTrusted() {
            UserDefaults.standard.set(true, forKey: "welcomed")
            welcome.show()
        }
    }

    // MARK: Menu

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false

        updateItem = NSMenuItem(title: "", action: #selector(installUpdate), keyEquivalent: "")
        updateItem.target = self
        updateItem.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        updateItem.isHidden = true
        menu.addItem(updateItem)

        permissionItem = NSMenuItem(title: "Conceder permissão de Acessibilidade…",
                                    action: #selector(openAccessibilitySettings), keyEquivalent: "")
        permissionItem.target = self
        menu.addItem(permissionItem)

        pickerItem = NSMenuItem()
        rebuildPicker()
        menu.addItem(pickerItem)
        let edit = NSMenuItem(title: "Criar ou editar desenhos…", action: #selector(showEditor), keyEquivalent: "")
        edit.target = self
        menu.addItem(edit)

        menu.addItem(.separator())
        func action(_ title: String, _ sel: Selector, _ key: String) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            item.keyEquivalentModifierMask = shortcutMask
            item.target = self
            menu.addItem(item)
            return item
        }
        layoutActionItems = [
            action("Girar as janelas", #selector(rotateChosen), "r"),
            action("Igualar os tamanhos", #selector(equalizeChosen), "e"),
            action("Desfazer o mosaico", #selector(undoChosen), "0"),
        ]

        menu.addItem(.separator())
        barsItem = NSMenuItem(title: "Ocultar Dock e barra de menus", action: #selector(toggleBars), keyEquivalent: "")
        barsItem.target = self
        menu.addItem(barsItem)
        loginItem = NSMenuItem(title: "Abrir ao ligar o Mac", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)

        menu.addItem(.separator())
        let info = Bundle.main.infoDictionary
        let version = NSMenuItem(title: "Mosaico \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))",
                                 action: nil, keyEquivalent: "")
        version.isEnabled = false
        menu.addItem(version)
        let help = NSMenuItem(title: "Boas-vindas e configuração…", action: #selector(showWelcome), keyEquivalent: "")
        help.target = self
        menu.addItem(help)
        checkItem = NSMenuItem(title: "Procurar atualizações", action: #selector(checkForUpdates), keyEquivalent: "")
        checkItem.target = self
        menu.addItem(checkItem)
        let credit = NSMenuItem(title: "Desenvolvido por withpaulo.com", action: #selector(openCredit), keyEquivalent: "")
        credit.target = self
        menu.addItem(credit)
        let quit = NSMenuItem(title: "Encerrar o Mosaico", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        permissionItem.isHidden = AXIsProcessTrusted()
        barsItem.state = UserDefaults.standard.bool(forKey: "barsHidden") ? .on : .off
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        checkItem.isHidden = !updater.isConfigured
        if updater.installing {
            updateItem.title = "Baixando a atualização…"
            updateItem.isEnabled = false
            updateItem.isHidden = false
        } else if let info = updater.available {
            updateItem.title = "Atualização disponível (\(info.version)) — clique para atualizar"
            updateItem.toolTip = info.notes
            updateItem.isEnabled = true
            updateItem.isHidden = false
        } else {
            updateItem.isHidden = true
        }
        let active = currentMosaic != nil
        for item in layoutActionItems { item.isEnabled = active }
    }

    private func rebuildPicker() {
        pickerItem.view = makeLayoutPicker(onPick: { [weak self] i in self?.applyPreset(i) },
                                           onEdit: { [weak self] in self?.showEditor() })
    }

    @objc private func showEditor() { editor.show() }

    // MARK: Ações

    private var currentMosaic: Mosaic? {
        guard let screen = NSScreen.underMouse else { return nil }
        return mosaics[.current(screen.displayID)]
    }

    @objc private func rotateChosen() { currentMosaic?.rotate() }
    @objc private func equalizeChosen() { currentMosaic?.equalize() }
    @objc private func undoChosen() { undoCurrent() }

    private func undoCurrent() {
        guard let m = currentMosaic else { return }
        mosaics[.current(m.displayID)] = nil
        m.dissolve(restore: true)
    }

    private func applyPreset(_ index: Int) {
        guard AXIsProcessTrusted() else { requestPermission(); return }
        if stageManagerEnabled {
            // O Stage Manager encolhe e reagrupa as janelas por conta própria; os dois não convivem.
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.messageText = "O Stage Manager está ligado"
            a.informativeText = "Ele reorganiza as janelas por conta própria e impede o Mosaico de funcionar. Você pode religá-lo depois na Central de Controle."
            a.addButton(withTitle: "Desligar o Stage Manager")
            a.addButton(withTitle: "Cancelar")
            guard a.runModal() == .alertFirstButtonReturn else { return }
            disableStageManager()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                if !stageManagerEnabled { self?.applyPreset(index) }
            }
            return
        }
        guard let screen = NSScreen.underMouse else { return }
        let id = MosaicKey.current(screen.displayID)
        let layouts = allLayouts()
        guard layouts.indices.contains(index) else { return }
        let root = layouts[index].build()
        // Proporções que o usuário deixou da última vez neste desenho.
        let ratiosKey = layouts[index].key.isEmpty ? "ratios.\(index)" : "ratios.\(layouts[index].key)"
        if let saved = UserDefaults.standard.array(forKey: ratiosKey) as? [[Double]] { root.restoreRatios(saved) }
        let presetShape = root.shape
        let zones = root.leaves
        for z in zones { z.fixed = true }

        // Mantém as janelas que já estão no mosaico e completa com as da frente.
        let old = mosaics[id]
        let oldLeaves = old?.root.leaves ?? []
        var tiles = (oldLeaves.compactMap { $0.tile } + oldLeaves.flatMap { $0.under }).filter { $0.isAlive }
        // Janelas que já pertencem ao mosaico de outra área de trabalho não entram neste.
        let taken = Set(mosaics.values.flatMap { $0.tiles }.map { $0.id })
        tiles += candidateTiles(in: flip(screen.frame), excluding: taken.union(tiles.map { $0.id }),
                                limit: max(0, zones.count - tiles.count))
        guard !tiles.isEmpty else {
            alert("Nenhuma janela para organizar",
                  "Abra as janelas que você quer nesta tela e escolha o desenho de novo. Janelas minimizadas ou em tela cheia não entram.")
            return
        }
        // Uma janela por zona; as que sobram ficam empilhadas atrás da última.
        for (i, t) in tiles.enumerated() {
            if i < zones.count { zones[i].tile = t } else { zones[zones.count - 1].under.append(t) }
        }
        old?.dissolve(restore: false)

        let mosaic = Mosaic(screen: screen, root: root)
        mosaic.onEmpty = { [weak self, weak mosaic] in
            guard let self, let mosaic, self.mosaics[id] === mosaic else { return }
            self.mosaics[id] = nil
            mosaic.dissolve(restore: false)
        }
        mosaic.onLayoutChanged = { [weak mosaic] in
            // Só salva enquanto as zonas ainda são as do desenho (sem zonas extras de encaixe).
            guard let root = mosaic?.root, root.shape == presetShape else { return }
            UserDefaults.standard.set(root.savedRatios, forKey: ratiosKey)
        }
        mosaic.isSpaceActive = { MosaicKey.current(id.display) == id }
        mosaics[id] = mosaic
        mosaic.apply(force: true)
        mosaic.fixOrdering()
    }

    private func reconcileAll(afterMouseUp: Bool) {
        for m in Array(mosaics.values) { m.reconcile(afterMouseUp: afterMouseUp) }
    }

    // MARK: Permissão

    private func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    @objc private func openAccessibilitySettings() {
        requestPermission()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Atualizações

    /// Ícone da barra de menus; ganha um ponto quando há atualização.
    private func refreshStatusIcon() {
        let base = thumbnail(presets[3].build(), size: NSSize(width: 20, height: 14))
        guard updater.available != nil else {
            statusItem.button?.image = base
            statusItem.button?.toolTip = "Mosaico"
            return
        }
        let img = NSImage(size: NSSize(width: 26, height: 14), flipped: false) { _ in
            base.draw(in: NSRect(x: 0, y: 0, width: 20, height: 14))
            NSColor.black.setFill()
            NSBezierPath(ovalIn: NSRect(x: 20.5, y: 8.5, width: 5.5, height: 5.5)).fill()
            return true
        }
        img.isTemplate = true
        statusItem.button?.image = img
        statusItem.button?.toolTip = "Mosaico: atualização disponível"
    }

    @objc private func installUpdate() {
        updater.install { [weak self] result in
            if case .failure(let e) = result { self?.alert("A atualização falhou", e.message) }
        }
    }

    @objc private func checkForUpdates() {
        updater.check { [weak self] found in
            if !found { self?.alert("O Mosaico está atualizado", "Você já tem a versão mais recente.") }
            else { self?.alert("Atualização disponível", "Abra o menu do Mosaico e clique em “Atualização disponível”.") }
        }
    }

    @objc private func showWelcome() { welcome.show() }

    @objc private func openCredit() {
        if let url = URL(string: "https://withpaulo.com") { NSWorkspace.shared.open(url) }
    }

    // MARK: Abrir ao ligar o Mac

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            alert("Não foi possível mudar a abertura automática",
                  "Confira em Ajustes do Sistema > Geral > Itens de Início. (\(error.localizedDescription))")
        }
    }

    /// Na primeira vez que roda instalado em Aplicativos, já se registra para abrir no login.
    private func registerLoginItemOnce() {
        let key = "loginItemConfigured"
        guard !UserDefaults.standard.bool(forKey: key), Bundle.main.bundlePath.hasPrefix("/Applications/") else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }

    // MARK: Dock e barra de menus

    private func runScript(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }

    @objc private func toggleBars() {
        let defaults = UserDefaults.standard
        let hide = !defaults.bool(forKey: "barsHidden")
        var dock = true, menuBar = true
        if hide {
            // Guarda como estava para devolver depois.
            guard let r = runScript("tell application \"System Events\" to tell dock preferences to get {autohide, autohide menu bar}"),
                  r.numberOfItems == 2 else { return scriptFailed() }
            defaults.set(r.atIndex(1)?.booleanValue ?? false, forKey: "dockWasHidden")
            defaults.set(r.atIndex(2)?.booleanValue ?? false, forKey: "menuBarWasHidden")
        } else {
            dock = defaults.bool(forKey: "dockWasHidden")
            menuBar = defaults.bool(forKey: "menuBarWasHidden")
        }
        let script = """
        tell application "System Events" to tell dock preferences
            set autohide to \(dock)
            set autohide menu bar to \(menuBar)
        end tell
        """
        guard runScript(script) != nil else { return scriptFailed() }
        defaults.set(hide, forKey: "barsHidden")
    }

    private func scriptFailed() {
        alert("Não foi possível mudar o Dock e a barra de menus",
              "Autorize o Mosaico a controlar o System Events em Ajustes do Sistema > Privacidade e Segurança > Automação e tente de novo.")
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    @objc private func quit() {
        for m in mosaics.values { m.dissolve(restore: false) }
        NSApp.terminate(nil)
    }
}

/// Teste de integração: organiza só as janelas do processo de teste, numa área pequena.
func runIntegrationTest(pid: pid_t) {
    let huge = CGRect(x: -1e5, y: -1e5, width: 2e5, height: 2e5)
    let found = candidateTiles(in: huge, excluding: [], limit: 99).filter { $0.pid == pid }
    print("janelas de teste:", found.count)
    guard found.count == 4, let screen = NSScreen.screens.first else { exit(1) }
    // Desenho "1 grande + 2 empilhadas", com só duas janelas: a terceira zona começa vazia.
    let root = presets[3].build()
    for z in root.leaves { z.fixed = true }
    root.leaves[0].tile = found[0]
    root.leaves[1].tile = found[1]
    let (c, d) = (found[2], found[3])
    // Área do teste; MOSAICO_TEST_ORIGIN="x,y" leva o teste para outra tela.
    let o = (ProcessInfo.processInfo.environment["MOSAICO_TEST_ORIGIN"] ?? "120,120").split(separator: ",").compactMap { Double($0) }
    let area = CGRect(x: o[0], y: o[1], width: 1000, height: 640)
    let m = Mosaic(screen: screen, root: root, rect: area)
    var failures = 0
    func check(_ label: String, _ ok: Bool) {
        if !ok { failures += 1 }
        print(ok ? "OK      " : "FALHOU  ", label)
    }
    /// Toda janela do mosaico está exatamente no quadro da zona dela.
    func framesMatch() -> Bool {
        m.root.leaves.allSatisfy { leaf in
            ((leaf.tile.map { [$0] } ?? []) + leaf.under).allSatisfy { t in
                guard let f = t.frame else { return false }
                return abs(f.minX - leaf.frame.minX) < 2 && abs(f.minY - leaf.frame.minY) < 2
                    && abs(f.width - leaf.frame.width) < 2 && abs(f.height - leaf.frame.height) < 2
            }
        }
    }
    func center(_ r: CGRect) -> CGPoint { CGPoint(x: r.midX, y: r.midY) }
    func drop(_ t: Tile, at p: CGPoint) -> Bool {
        guard let target = m.dropTarget(at: p, dragged: t.id) else { return false }
        m.perform(target, tile: t)
        return true
    }
    func after(_ t: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
    m.apply(force: true)
    m.fixOrdering()
    after(0.6) {
        let zones = m.root.leaves
        check("desenho com zona vazia: 3 zonas, 2 janelas, quadros certos",
              zones.count == 3 && m.tiles.count == 2 && zones[2].tile == nil && framesMatch())
        let order = onScreenWindows().map { $0.id }
        let names: [CGWindowID: String] = Dictionary(uniqueKeysWithValues:
            m.tiles.map { ($0.id, "janela") } + m.dividers.map { (CGWindowID($0.windowNumber), "divisoria") }
            + [(CGWindowID(m.backdrop.windowNumber), "fundo")])
        let seq = order.compactMap { names[$0] }
        check("fundo e divisorias atras das janelas: \(seq)",
              seq == ["divisoria", "divisoria", "janela", "janela", "fundo"])
        // Arrastar a divisória bem para a esquerda: para no tamanho mínimo que o app aceita (300), não em 160.
        m.beginAdjust()
        let s0 = dividerSpecs(m.root, gap: tileGap)[0]
        let start0 = (s0.node.ratios[0], s0.node.ratios[1])
        m.live { s0.node.moveDivider(0, from: start0, by: -400, gap: tileGap) }
        check("divisoria para no tamanho minimo do app (largura \(zones[0].frame.width))",
              abs(zones[0].frame.width - 300) < 3 && framesMatch())
        m.live { s0.node.moveDivider(0, from: start0, by: 0, gap: tileGap) }
        m.dragging = false
        // Janela de fora solta no miolo da zona vazia.
        check("janela de fora entra na zona vazia", drop(c, at: center(zones[2].frame)) && zones[2].tile === c)
        after(0.5) {
            check("quadros apos entrar na zona vazia", framesMatch() && m.root.leaves.count == 3)
            // Puxar a borda direita da janela grande 100 pt para a esquerda: as duas da direita alargam.
            let ls = m.root.leaves
            let big = ls[0].frame
            var narrow = big
            narrow.size.width -= 100
            found[0].setFrame(narrow)
            m.followResize(of: found[0].id, bounds: narrow)
            check("borda direita da grande: as duas vizinhas alargam juntas",
                  abs(ls[1].frame.minX - (narrow.maxX + tileGap)) < 2 && abs(ls[2].frame.minX - ls[1].frame.minX) < 1
                  && abs(ls[1].frame.maxX - area.maxX) < 1 && abs(ls[0].frame.width - narrow.width) < 2)
            // Puxar a borda de baixo da janela de cima 60 pt para cima: a de baixo cresce.
            var shorter = ls[1].frame
            shorter.size.height -= 60
            m.followResize(of: found[1].id, bounds: shorter)
            check("borda de baixo: a janela de baixo cresce",
                  abs(ls[2].frame.minY - (shorter.maxY + tileGap)) < 2 && abs(ls[2].frame.maxY - area.maxY) < 1)
            let saved = m.root.savedRatios
            let fresh = presets[3].build()
            fresh.restoreRatios(saved)
            fresh.layout(in: area, gap: tileGap)
            check("proporcoes salvas reproduzem o mesmo desenho",
                  fresh.shape == m.root.shape && zip(fresh.leaves, ls).allSatisfy { abs($0.frame.minX - $1.frame.minX) < 1 && abs($0.frame.height - $1.frame.height) < 1 })
            // Volta ao tamanho inicial para os passos seguintes.
            m.followResize(of: found[1].id, bounds: CGRect(x: shorter.minX, y: shorter.minY, width: shorter.width, height: shorter.height + 60))
            m.followResize(of: found[0].id, bounds: big)
            m.apply(force: true)
            // Outra janela de fora solta no miolo de uma zona ocupada: empilha.
            let z0 = m.root.leaves[0]
            check("janela de fora empilha sobre zona ocupada",
                  drop(d, at: center(z0.frame)) && z0.tile === d && z0.under.first === found[0])
            let s = dividerSpecs(m.root, gap: tileGap)[0]
            s.node.moveDivider(0, from: (s.node.ratios[0], s.node.ratios[1]), by: 150, gap: tileGap)
            m.apply(live: true)
            after(0.5) {
                check("divisoria +150: visivel e empilhada acompanham a zona",
                      framesMatch() && abs(z0.frame.width - 646) < 2)
                // Janela do mosaico arrastada para outra zona ocupada: trocam de lugar.
                let z1 = m.root.leaves[1], z2 = m.root.leaves[2]
                check("troca entre duas zonas", drop(c, at: center(z1.frame)) && z1.tile === c && z2.tile === found[1])
                // Janela arrastada para a borda direita da tela: zona nova de lado inteiro; a antiga fica vazia.
                check("borda da tela cria zona de lado inteiro",
                      drop(c, at: CGPoint(x: area.maxX - 5, y: area.midY)) && z1.tile == nil && m.root.leaves.count == 4)
                after(0.5) {
                    let right = m.root.leaves.max(by: { $0.frame.maxX < $1.frame.maxX })!
                    check("zona nova ocupa a altura toda", right.tile === c && right.frame.height == area.height && framesMatch())
                    // Solta na metade de cima da zona de outra janela: divide a zona.
                    let p = CGPoint(x: z2.frame.midX, y: z2.frame.minY + 12)
                    check("soltar na borda de uma zona divide a zona", drop(c, at: p) && m.root.leaves.count == 4)
                    after(0.5) {
                        check("quadros apos dividir", framesMatch())
                        // Tirar a janela visivel de uma zona traz de volta a que estava empilhada.
                        m.remove(windowID: d.id)
                        check("tirar a visivel revela a empilhada", z0.tile === found[0] && z0.under.isEmpty)
                        m.remove(windowID: c.id)
                        after(0.5) {
                            check("zona criada por encaixe some; a do desenho fica vazia",
                                  m.root.leaves.count == 3 && z1.tile == nil && framesMatch())
                            m.rotate()
                            after(0.5) {
                                check("girar", framesMatch() && m.tiles.count == 2)
                                let ts = m.tiles
                                m.dissolve(restore: true)
                                after(0.5) {
                                    let back = ts.allSatisfy { t in
                                        guard let f = t.frame else { return false }
                                        return abs(f.minX - t.original.minX) < 2 && abs(f.minY - t.original.minY) < 2
                                            && abs(f.width - t.original.width) < 2
                                    }
                                    check("desfazer devolve as janelas e fecha o fundo", back && !m.backdrop.isVisible)
                                    print(failures == 0 ? "INTEGRACAO OK" : "INTEGRACAO COM \(failures) FALHAS")
                                    exit(failures == 0 ? 0 : 1)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

if let i = CommandLine.arguments.firstIndex(of: "--render-demo"), CommandLine.arguments.count > i + 1 {
    // Gera as ilustrações da página do projeto.
    _ = NSApplication.shared
    let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? renderDemoScene(dragging: false)?.write(to: dir.appendingPathComponent("mosaico.png"))
    try? renderDemoScene(dragging: true)?.write(to: dir.appendingPathComponent("arrastar.png"))
    try? WelcomeController { _ in }.snapshot()?.write(to: dir.appendingPathComponent("boas-vindas.png"))
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--render-picker"), CommandLine.arguments.count > i + 1 {
    // Diagnóstico: grava a grade do menu como imagem.
    _ = NSApplication.shared
    let v = makeLayoutPicker(onPick: { _ in }, onEdit: {})
    let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
    v.cacheDisplay(in: v.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

if let i = CommandLine.arguments.firstIndex(of: "--render-editor"), CommandLine.arguments.count > i + 1 {
    // Diagnóstico: monta um desenho no editor pelos mesmos comandos dos botões e grava a janela como imagem.
    _ = NSApplication.shared
    let e = EditorController {}
    // (ação, zona): 0 divide lado a lado, 1 divide em cima/embaixo, 2 remove.
    let data = e.snapshot(steps: [(0, 1), (1, 2), (1, 0), (2, 1)])
    print("formato:", e.currentShape)
    try? data?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
    exit(0)
}

if CommandLine.arguments.contains("--selftest") {
    exit(runSelfTest() ? 0 : 1)
}

if ProcessInfo.processInfo.environment["MOSAICO_UPDATE_TEST"] != nil {
    // Diagnóstico: esta cópia do app procura, baixa e instala a atualização, sem reabrir.
    let updater = Updater()
    updater.check { found in
        print("atualizacao encontrada:", found, updater.available?.version ?? "-")
        guard found else { exit(2) }
        updater.install(relaunch: false) { result in
            switch result {
            case .success: print("ATUALIZADO"); exit(0)
            case .failure(let e): print("RECUSADO:", e.message); exit(3)
            }
        }
    }
    RunLoop.main.run()
}

let bundleID = Bundle.main.bundleIdentifier ?? ""
if !bundleID.isEmpty, NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).count > 1 {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
