import AppKit

/// Ícone na barra de menu: mostra o estado da conexão e tem "Sair".
final class MenuBar: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let statusLine = NSMenuItem(title: "Esperando o Android…", action: nil, keyEquivalent: "")
    private let onQuit: () -> Void

    init(onQuit: @escaping () -> Void) {
        self.onQuit = onQuit
        super.init()
        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Sair do DroidDock", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        item.menu = menu
        setStatus("Esperando o Android (USB ou Wi-Fi)…", connected: false)
    }

    func setStatus(_ text: String, connected: Bool) {
        DispatchQueue.main.async { [self] in
            statusLine.title = text
            let image = NSImage(systemSymbolName: connected ? "rectangle.on.rectangle.fill" : "rectangle.on.rectangle",
                                accessibilityDescription: "DroidDock")
            image?.isTemplate = true
            item.button?.image = image
            item.button?.toolTip = "DroidDock: \(text)"
        }
    }

    @objc private func quit() { onQuit() }
}
