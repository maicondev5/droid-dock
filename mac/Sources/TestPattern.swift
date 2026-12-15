import AppKit

/// `serve --teste`: uma barra branca atravessa a tela virtual a 60 fps, para medir a latência
/// com movimento constante sem ninguém mexer no mouse.
final class TestPattern {
    private var window: NSWindow?
    private var timer: Timer?

    func show(on displayID: CGDirectDisplayID) {
        guard window == nil else { return }
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[key] as? NSNumber)?.uint32Value == displayID })
        else { return log("tela de teste: display \(displayID) não encontrado") }

        let size = screen.frame.size
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false // quem segura a janela é o ARC
        w.level = .floating
        w.backgroundColor = .black
        w.ignoresMouseEvents = true
        w.contentView!.wantsLayer = true
        let bar = CALayer()
        bar.backgroundColor = NSColor.white.cgColor
        bar.frame = CGRect(x: 0, y: 0, width: size.width / 20, height: size.height)
        w.contentView!.layer!.addSublayer(bar)
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        window = w

        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { _ in
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bar.frame.origin.x = (bar.frame.origin.x + size.width / 120).truncatingRemainder(dividingBy: size.width)
            CATransaction.commit()
        }
        log("tela de teste ligada (barra em movimento).")
    }

    func hide() {
        timer?.invalidate()
        window?.close()
        timer = nil
        window = nil
    }
}
