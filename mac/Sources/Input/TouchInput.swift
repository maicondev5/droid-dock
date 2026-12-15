import AppKit
import ApplicationServices

/// TOUCH do Android vira mouse no Mac, sempre dentro da tela virtual (nunca nas outras telas).
/// O Android já interpreta os gestos; aqui só converte coordenadas e injeta CGEvent.
final class TouchInput {
    enum Kind: UInt8 { case down, move, up, scroll, rightClick }

    private let displayID: CGDirectDisplayID
    private var leftDown = false
    private var last = CGPoint.zero
    private var clickCount = 0
    private var lastClick = Date.distantPast
    private var askedPermission = false

    init(displayID: CGDirectDisplayID) { self.displayID = displayID }

    /// Conteúdo: tipo u8, x f32, y f32 (0 a 1; no scroll, o deslocamento do dedo em fração da tela).
    func handle(_ payload: Data) {
        let b = [UInt8](payload)
        guard b.count >= 9, let kind = Kind(rawValue: b[0]) else { return }
        func f32(_ i: Int) -> CGFloat {
            CGFloat(Float(bitPattern: UInt32(b[i]) << 24 | UInt32(b[i + 1]) << 16 | UInt32(b[i + 2]) << 8 | UInt32(b[i + 3])))
        }
        let (x, y) = (f32(1), f32(5))
        guard checkPermission() else { return }

        let bounds = CGDisplayBounds(displayID) // pontos, coordenadas globais (origem no topo-esquerdo)
        let p = CGPoint(x: bounds.minX + min(max(x, 0), 1) * (bounds.width - 1),
                        y: bounds.minY + min(max(y, 0), 1) * (bounds.height - 1))
        switch kind {
        case .down:
            let now = Date()
            let near = hypot(p.x - last.x, p.y - last.y) < 8
            clickCount = now.timeIntervalSince(lastClick) < NSEvent.doubleClickInterval && near ? clickCount + 1 : 1
            lastClick = now
            leftDown = true
            post(.leftMouseDown, p)
        case .move:
            post(leftDown ? .leftMouseDragged : .mouseMoved, p)
        case .up:
            leftDown = false
            post(.leftMouseUp, p)
        case .scroll:
            // Rolagem "natural": o conteúdo segue o dedo.
            CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                    wheel1: Int32((y * bounds.height).rounded()), wheel2: Int32((x * bounds.width).rounded()), wheel3: 0)?
                .post(tap: .cghidEventTap)
        case .rightClick:
            clickCount = 1
            post(.rightMouseDown, p, button: .right)
            post(.rightMouseUp, p, button: .right)
        }
    }

    private func post(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton = .left) {
        last = p
        guard let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        if type != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount)) }
        e.post(tap: .cghidEventTap)
    }

    /// Sem Acessibilidade o macOS descarta os eventos em silêncio. Pede uma vez, no primeiro toque.
    private func checkPermission() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !askedPermission {
            askedPermission = true
            _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
            log("""
            o toque precisa da permissão de Acessibilidade para mexer o mouse.
            Ajustes do Sistema > Privacidade e Segurança > Acessibilidade: libere o Terminal (ou o app que roda o droiddock).
            """)
        }
        return false
    }
}
