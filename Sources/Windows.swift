import AppKit
import ApplicationServices

@_silgen_name("_AXUIElementGetWindow")
func _AXUIElementGetWindow(_ element: AXUIElement, _ id: UnsafeMutablePointer<CGWindowID>) -> AXError

@_silgen_name("_CGSDefaultConnection")
private func _CGSDefaultConnection() -> Int32

@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ cid: Int32, _ target: Int32, _ key: CFString, _ value: CFTypeRef) -> Int32

@_silgen_name("CGSCopyManagedDisplaySpaces")
private func CGSCopyManagedDisplaySpaces(_ cid: Int32) -> CFArray

/// A área de trabalho (Space) que está à vista em cada tela agora.
/// Devolve 0 se o sistema não informar; aí o app trata a tela como uma área só.
func currentSpace(of display: CGDirectDisplayID) -> UInt64 {
    guard let list = CGSCopyManagedDisplaySpaces(_CGSDefaultConnection()) as? [[String: Any]] else { return 0 }
    let uuid = CGDisplayCreateUUIDFromDisplayID(display).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
    // Com "Telas têm Spaces separados" desligado, só existe a entrada "Main".
    let entry = list.first { ($0["Display Identifier"] as? String) == uuid }
        ?? list.first { ($0["Display Identifier"] as? String) == "Main" }
    guard let current = entry?["Current Space"] as? [String: Any] else { return 0 }
    return (current["id64"] as? NSNumber)?.uint64Value ?? (current["ManagedSpaceID"] as? NSNumber)?.uint64Value ?? 0
}

/// Permite trocar o cursor (setas de redimensionar) mesmo com outro app em primeiro plano.
func allowCursorInBackground() {
    let cid = _CGSDefaultConnection()
    _ = CGSSetConnectionProperty(cid, cid, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
}

/// Converte entre coordenadas do AppKit (origem embaixo) e da Acessibilidade (origem em cima).
func flip(_ r: CGRect) -> CGRect {
    let h = NSScreen.screens.first?.frame.maxY ?? 0
    return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Área útil da tela (sem barra de menus, Dock e recorte da câmera), em coordenadas de Acessibilidade.
    var tilingRect: CGRect {
        var v = visibleFrame
        let safeTop = frame.maxY - safeAreaInsets.top
        if v.maxY > safeTop { v.size.height = safeTop - v.minY }
        return flip(v)
    }

    static var underMouse: NSScreen? {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main
    }
}

private func axCopy(_ el: AXUIElement, _ attr: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
}

private func axBool(_ el: AXUIElement, _ attr: String) -> Bool? {
    axCopy(el, attr) as? Bool
}

private func axSettable(_ el: AXUIElement, _ attr: String) -> Bool {
    var b: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(el, attr as CFString, &b) == .success && b.boolValue
}

/// Uma janela de outro app controlada pelo mosaico.
final class Tile {
    let ax: AXUIElement
    let id: CGWindowID
    let pid: pid_t
    let original: CGRect
    /// Último quadro pedido à janela.
    var lastSet: CGRect = .null
    /// Quadro real da janela depois de assentar (nulo enquanto não foi lido).
    var settled: CGRect = .null
    /// Menor tamanho que o app aceitou neste ajuste (zero = ainda não se sabe).
    var minSize: CGSize = .zero

    init(ax: AXUIElement, id: CGWindowID, pid: pid_t, original: CGRect) {
        self.ax = ax
        self.id = id
        self.pid = pid
        self.original = original
    }

    var frame: CGRect? {
        guard let pv = axCopy(ax, kAXPositionAttribute), let sv = axCopy(ax, kAXSizeAttribute),
              CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    var isAlive: Bool {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(ax, kAXMinimizedAttribute as CFString, &v)
        if err == .invalidUIElement { return false }
        if err == .success, (v as? Bool) == true { return false }
        if axBool(ax, "AXFullScreen") == true { return false }
        return true
    }

    func setFrame(_ r: CGRect, quick: Bool = false) {
        var p = r.origin
        var s = r.size
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else { return }
        // Tamanho antes e depois da posição: evita que o sistema limite o
        // tamanho pela posição antiga da janela.
        if !quick { AXUIElementSetAttributeValue(ax, kAXSizeAttribute as CFString, sv) }
        AXUIElementSetAttributeValue(ax, kAXPositionAttribute as CFString, pv)
        AXUIElementSetAttributeValue(ax, kAXSizeAttribute as CFString, sv)
        lastSet = r
    }
}

struct ScreenWindow {
    let id: CGWindowID
    let pid: pid_t
    let bounds: CGRect
}

/// Janelas normais visíveis, da frente para o fundo.
func onScreenWindows() -> [ScreenWindow] {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] else { return [] }
    return list.compactMap { w in
        guard (w[kCGWindowLayer as String] as? Int) == 0,
              let id = w[kCGWindowNumber as String] as? CGWindowID,
              let pid = w[kCGWindowOwnerPID as String] as? pid_t,
              let b = w[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: b) else { return nil }
        if let alpha = w[kCGWindowAlpha as String] as? Double, alpha <= 0 { return nil }
        return ScreenWindow(id: id, pid: pid, bounds: bounds)
    }
}

/// Cria o controle de uma janela específica, se ela puder entrar no mosaico.
func makeTile(for w: ScreenWindow) -> Tile? {
    let app = AXUIElementCreateApplication(w.pid)
    AXUIElementSetMessagingTimeout(app, 0.5)
    for el in (axCopy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
        var wid: CGWindowID = 0
        guard _AXUIElementGetWindow(el, &wid) == .success, wid == w.id else { continue }
        guard (axCopy(el, kAXSubroleAttribute) as? String) == (kAXStandardWindowSubrole as String),
              axBool(el, "AXFullScreen") != true,
              axSettable(el, kAXPositionAttribute), axSettable(el, kAXSizeAttribute) else { return nil }
        return Tile(ax: el, id: w.id, pid: w.pid, original: w.bounds)
    }
    return nil
}

/// Quadro atual de uma janela, pelo servidor de janelas.
func windowBounds(_ id: CGWindowID) -> CGRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
          let b = list.first?[kCGWindowBounds as String] as? NSDictionary else { return nil }
    return CGRect(dictionaryRepresentation: b)
}

/// Posição do mouse em coordenadas de Acessibilidade.
var mouseAX: CGPoint { flip(CGRect(origin: NSEvent.mouseLocation, size: .zero)).origin }

/// Janelas que podem entrar no mosaico dentro de `screenRect`, da frente para o fundo.
func candidateTiles(in screenRect: CGRect, excluding: Set<CGWindowID>, limit: Int) -> [Tile] {
    guard limit > 0 else { return [] }
    let me = getpid()
    var axWindows: [pid_t: [CGWindowID: AXUIElement]] = [:]
    var out: [Tile] = []
    for w in onScreenWindows() {
        guard w.pid != me, !excluding.contains(w.id),
              w.bounds.width >= 100, w.bounds.height >= 100,
              screenRect.contains(CGPoint(x: w.bounds.midX, y: w.bounds.midY)) else { continue }
        if axWindows[w.pid] == nil {
            let app = AXUIElementCreateApplication(w.pid)
            AXUIElementSetMessagingTimeout(app, 0.5)
            var map: [CGWindowID: AXUIElement] = [:]
            for el in (axCopy(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                var wid: CGWindowID = 0
                if _AXUIElementGetWindow(el, &wid) == .success { map[wid] = el }
            }
            axWindows[w.pid] = map
        }
        guard let el = axWindows[w.pid]?[w.id],
              (axCopy(el, kAXSubroleAttribute) as? String) == (kAXStandardWindowSubrole as String),
              axBool(el, kAXMinimizedAttribute) != true,
              axBool(el, "AXFullScreen") != true,
              axSettable(el, kAXPositionAttribute), axSettable(el, kAXSizeAttribute) else { continue }
        let tile = Tile(ax: el, id: w.id, pid: w.pid, original: w.bounds)
        // Miniaturas (Stage Manager, Mission Control) têm tamanho real diferente do que aparece na tela.
        guard let real = tile.frame, abs(real.width - w.bounds.width) < 4, abs(real.height - w.bounds.height) < 4 else { continue }
        out.append(tile)
        if out.count == limit { break }
    }
    return out
}

// MARK: - Stage Manager

var stageManagerEnabled: Bool {
    UserDefaults(suiteName: "com.apple.WindowManager")?.bool(forKey: "GloballyEnabled") ?? false
}

func disableStageManager() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
    p.arguments = ["write", "com.apple.WindowManager", "GloballyEnabled", "-bool", "false"]
    try? p.run()
    p.waitUntilExit()
}
