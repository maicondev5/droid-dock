import AppKit
import CoreGraphics
import CoreMedia
import Foundation
import VirtualDisplay

//   droiddock [serve] [--no-hidpi] [--bitrate Mbps] [--teste]  ícone na barra de menu; espera o Android por USB ou Wi-Fi
//   droiddock display [LxA] [--no-hidpi]           cria a tela virtual até Ctrl-C
//   droiddock record <arq.h264> [LxA] [--no-hidpi] cria a tela virtual e grava o vídeo dela
//   droiddock record <arq.h264> --main             plano B: grava a tela principal (ou --display <id>)

setvbuf(stdout, nil, _IOLBF, 0) // log linha a linha mesmo redirecionado para arquivo
var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    defer { args.removeSubrange(i...i + 1) }
    return args[i + 1]
}
func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data("erro: \(msg)\n".utf8))
    exit(1)
}
func log(_ msg: String) {
    let t = Date().formatted(date: .omitted, time: .standard)
    print("[\(t)] \(msg)")
}

let usage = """
uso: droiddock [serve] [--no-hidpi] [--bitrate Mbps] [--teste]
     droiddock display [LxA] [--no-hidpi]
     droiddock record <arq.h264> [LxA] [--no-hidpi] [--main | --display <id>]
"""
let noHiDPI = flag("--no-hidpi")
let useMain = flag("--main")
let displayArg = option("--display")
let testPattern = flag("--teste")
guard let bitrateMbps = Double(option("--bitrate") ?? "8"), bitrateMbps > 0 else { fail("--bitrate precisa ser um número em Mbps, ex.: 12") }
let bitrate = Int(bitrateMbps * 1_000_000)
/// Relógio do Mac em µs, o mesmo dos timestamps de captura (host time).
func nowUs() -> UInt64 { UInt64(CMClockGetTime(CMClockGetHostTimeClock()).seconds * 1_000_000) }
// Sem comando = serve (é assim que o DroidDock.app abre).
let command = args.isEmpty || args[0].hasPrefix("-") ? "serve" : args.removeFirst()
let file = command == "record" && !args.isEmpty ? args.removeFirst() : nil
// Padrão: Redmi Note 8 deitado. No `serve` o tamanho vem do HELLO do Android.
var (width, height) = (2340, 1080)
if let size = args.first {
    let parts = size.split(separator: "x").compactMap { Int($0) }
    guard parts.count == 2 else { fail("tamanho inválido '\(size)', use LxA, ex.: 2340x1080") }
    (width, height) = (parts[0], parts[1])
}

var virtualDisplay: DDVirtualDisplay?
/// Objetos criados dentro do `switch` que precisam viver até o fim do processo (timers, vigia do adb, menu).
var keepAlive: [AnyObject] = []
func createVirtualDisplay() -> CGDirectDisplayID {
    let vd = DDVirtualDisplay(name: "DroidDock", width: UInt(width), height: UInt(height),
                              refreshRate: 60, hiDPI: !noHiDPI)
    guard vd.displayID != 0 else {
        fail("""
        o macOS recusou criar a tela virtual (CGVirtualDisplay).
        Plano B: crie a tela com o BetterDisplay ou um plugue HDMI dummy e grave com --display <id> ou --main.
        """)
    }
    virtualDisplay = vd
    log("tela virtual criada: id \(vd.displayID), \(width)x\(height) @60Hz, HiDPI \(!noHiDPI ? "ligado" : "desligado")")
    return vd.displayID
}

let captureHelp = "Se for permissão: Ajustes do Sistema > Privacidade e Segurança > Gravação de Tela, libere o DroidDock (ou o Terminal) e abra de novo."

var cleanup: [() async -> Void] = []
func shutdown() {
    Task { @MainActor in
        for step in cleanup.reversed() { await step() }
        virtualDisplay?.destroy() // sem isso fica uma tela fantasma
        print("\nencerrado.")
        exit(0)
    }
}
signal(SIGINT, SIG_IGN)
let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
sigint.setEventHandler(handler: shutdown)
sigint.resume()

/// Código de pareamento do Wi-Fi: o celular recebe pelo USB e apresenta no HELLO pela rede.
func pairingToken() -> Data {
    // Dentro do .app a suíte com o próprio bundle id vem nil; o .standard já é esse domínio.
    let defaults = UserDefaults(suiteName: "app.droiddock.mac") ?? .standard
    if let t = defaults.data(forKey: "pairingToken"), t.count == 16 { return t }
    let t = Data((0..<16).map { _ in UInt8.random(in: .min ... .max) }) // gerador seguro do sistema
    defaults.set(t, forKey: "pairingToken")
    return t
}

switch (command, file) {
case ("display", _):
    _ = createVirtualDisplay()
    print("Ctrl-C para destruir a tela.")

case ("serve", _):
    let menu = MenuBar(onQuit: shutdown)
    keepAlive.append(menu)
    if let adb = ADB() {
        adb.watch(port: Message.port)
        keepAlive.append(adb)
    } else {
        log("adb não encontrado: só Wi-Fi. Para o USB, instale com `brew install android-platform-tools`.")
    }
    let queue = DispatchQueue(label: "droiddock.session", qos: .userInteractive)
    let token = pairingToken()
    let server: Server
    do {
        server = try Server(port: Message.port, queue: queue, serviceName: Host.current().localizedName ?? "Mac")
    } catch {
        fail("não consegui abrir a porta \(Message.port): \(error). Outro droiddock já está aberto?")
    }
    server.authorize = { payload, isLocal in
        if isLocal { return nil } // USB (adb reverse) ou o próprio Mac
        guard let hello = Message.parseHello(payload), hello.token == token else {
            return "este celular ainda não foi pareado com o Mac. Conecte uma vez pelo cabo USB e depois use o Wi-Fi."
        }
        return nil
    }
    // Área de transferência: o macOS não avisa quando muda, então olha o changeCount a cada 0,5 s
    // (só lê o texto quando mudou e há um celular conectado). Tudo na fila principal.
    let pasteboard = NSPasteboard.general
    var clipSynced = pasteboard.changeCount // já está igual nos dois lados (ou é de antes de abrir)
    var clipConnected = false
    var clipEpoch = 0 // muda a cada desconexão: um "conectado" atrasado de uma conexão velha não vale
    let clipTimer = DispatchSource.makeTimerSource(queue: .main)
    clipTimer.schedule(deadline: .now() + 0.5, repeating: 0.5)
    clipTimer.setEventHandler {
        guard clipConnected, pasteboard.changeCount != clipSynced else { return }
        clipSynced = pasteboard.changeCount
        guard let text = pasteboard.string(forType: .string), !text.isEmpty,
              text.utf8.count <= Message.maxClipboard else { return }
        log("copiado no Mac (\(text.count) caracteres): mandando para o celular.")
        queue.async { server.send(Message.frame(.clipboard, Data(text.utf8))) }
    }
    clipTimer.resume()
    keepAlive.append(clipTimer)

    log("esperando o Android na porta \(Message.port): USB (adb reverse) ou Wi-Fi (mDNS _droiddock._tcp).")

    var session: StreamSession?
    var displayID: CGDirectDisplayID = 0
    /// O celular pediu a tela principal do Mac (botão no Android). Vale até ele pedir a estendida de volta.
    var showMain = false
    var streamGeneration = 0 // só o último startStream vale (duas trocas seguidas)
    var touch: TouchInput?
    var closeTimer: DispatchWorkItem?
    let pattern = TestPattern()

    // Estatística do lado do Mac: captura -> codificado (fila droiddock.stats).
    let statsQueue = DispatchQueue(label: "droiddock.stats")
    var frames = 0, bytes = 0, delaySum: Int64 = 0, delayMax = Int64.min, delayMin = Int64.max
    let stats = DispatchSource.makeTimerSource(queue: statsQueue)
    stats.schedule(deadline: .now() + 2, repeating: 2)
    stats.setEventHandler {
        guard frames > 0 else { return }
        log(String(format: "Mac: %d fps, captura→codificado média %.1f ms (mín %.1f, máx %.1f), %.1f Mbit/s",
                   frames / 2, Double(delaySum) / Double(frames) / 1000, Double(delayMin) / 1000,
                   Double(delayMax) / 1000, Double(bytes) * 8 / 2 / 1_000_000))
        frames = 0; bytes = 0; delaySum = 0; delayMax = .min; delayMin = .max
    }
    stats.resume()
    keepAlive.append(stats)

    func endSession() {
        if let s = session { Task { await s.stop() } }
        session = nil
    }
    func closeDisplay() {
        guard displayID != 0 else { return }
        DispatchQueue.main.async {
            pattern.hide()
            virtualDisplay?.destroy()
            virtualDisplay = nil
        }
        displayID = 0
        touch = nil
        log("tela virtual fechada.")
    }

    server.onDisconnect = {
        endSession()
        DispatchQueue.main.async { clipConnected = false; clipEpoch += 1 }
        log("Android desconectou.")
        menu.setStatus("Esperando o Android (USB ou Wi-Fi)…", connected: false)
        // Fecha a tela virtual se ninguém reconectar em 5 s; uma queda rápida não joga as janelas de volta.
        let work = DispatchWorkItem { closeDisplay() }
        closeTimer = work
        queue.asyncAfter(deadline: .now() + 5, execute: work)
    }
    /// Começa a mandar a tela virtual, ou a principal se `showMain`, para a conexão ativa.
    func startStream() {
        endSession()
        let target = showMain ? CGMainDisplayID() : displayID
        touch = TouchInput(displayID: target)
        streamGeneration += 1
        let mine = streamGeneration
        let generation = server.generation
        let current = { server.generation == generation && streamGeneration == mine }
        let peer = server.peer
        Task {
            guard var (w, h) = await StreamSession.pixelSize(of: target) else { return log("tela sem modo ativo") }
            if showMain {
                // Encolhe para caber no celular: a principal costuma ser maior e de outro formato.
                let scale = min(1, Double(width) / Double(w), Double(height) / Double(h))
                (w, h) = (Int(Double(w) * scale) & ~1, Int(Double(h) * scale) & ~1) // H.264 quer pares
            }
            queue.sync {
                guard current() else { return }
                server.send(Message.config(width: w, height: h, mainDisplay: showMain))
                if peer == "USB" { server.send(Message.frame(.pair, token)) } // libera o Wi-Fi para este celular
            }
            do {
                let s = try await StreamSession(displayID: target, width: w, height: h,
                                                bitrate: bitrate, queue: queue) { nal, key, ts in
                    server.send(Message.video(nal, timestampUs: ts, keyframe: key))
                    let delay = Int64(nowUs()) - Int64(ts)
                    statsQueue.async {
                        frames += 1; bytes += nal.count; delaySum += delay
                        delayMax = max(delayMax, delay); delayMin = min(delayMin, delay)
                    }
                }
                queue.async {
                    guard current() else { Task { await s.stop() }; return }
                    session = s
                    let what = showMain ? "tela principal" : "tela estendida"
                    log("transmitindo \(what) \(w)x\(h) a \(bitrateMbps) Mbit/s por \(peer).")
                    menu.setStatus("Conectado por \(peer): \(what), \(w)×\(h)", connected: true)
                    if testPattern, !showMain { DispatchQueue.main.async { pattern.show(on: displayID) } }
                }
            } catch {
                log("captura falhou: \(error)\n\(captureHelp)")
                menu.setStatus("Sem permissão de Gravação de Tela (veja Ajustes do Sistema)", connected: false)
            }
        }
    }

    server.onMessage = { type, payload in
        switch type {
        case .hello:
            guard let hello = Message.parseHello(payload) else { return log("HELLO inválido") }
            log("HELLO por \(server.peer): \(hello.width)x\(hello.height) @\(hello.refreshRate)Hz")
            closeTimer?.cancel()
            closeTimer = nil
            // O que foi copiado no Mac enquanto estava longe vai daqui a 1 s. Se o celular também copiou algo,
            // a cópia dele chega antes e vale nos dois lados (senão cada lado ficaria com a do outro).
            DispatchQueue.main.async {
                let epoch = clipEpoch
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if clipEpoch == epoch { clipConnected = true } }
            }
            endSession()
            if displayID != 0, (width, height) != (hello.width, hello.height) { closeDisplay() } // outro celular
            if displayID == 0 {
                (width, height) = (hello.width, hello.height)
                displayID = DispatchQueue.main.sync { createVirtualDisplay() }
            }
            startStream()
        case .switchDisplay:
            let main = payload.first == 1
            guard main != showMain else { return }
            showMain = main
            log("celular pediu a \(main ? "tela principal" : "tela estendida").")
            startStream()
        case .clipboard:
            guard payload.count <= Message.maxClipboard, let text = String(data: payload, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
                clipSynced = pasteboard.changeCount // não devolve para o celular
                log("copiado no celular (\(text.count) caracteres): pronto para colar no Mac.")
            }
        case .keyframeRequest:
            session?.requestKeyframe()
        case .touch:
            touch?.handle(payload)
        case .ping:
            server.send(Message.pong(ping: payload, macTimeUs: nowUs()))
        default:
            break
        }
    }
    cleanup.append { await withCheckedContinuation { done in queue.async { endSession(); done.resume() } } }

case ("record", let path?):
    let displayID: CGDirectDisplayID
    if useMain { displayID = CGMainDisplayID() }
    else if let d = displayArg {
        guard let id = CGDirectDisplayID(d) else { fail("id de display inválido: \(d)") }
        displayID = id
    }
    else { displayID = createVirtualDisplay() }

    FileManager.default.createFile(atPath: path, contents: nil)
    guard let out = FileHandle(forWritingAtPath: path) else { fail("não consegui abrir \(path)") }

    Task {
        guard let (w, h) = await StreamSession.pixelSize(of: displayID) else { fail("display \(displayID) sem modo ativo") }
        var frames = 0, keyframes = 0, bytes = 0
        let session: StreamSession
        do {
            session = try await StreamSession(displayID: displayID, width: w, height: h, bitrate: bitrate,
                                              queue: DispatchQueue(label: "droiddock.record")) { data, isKey, _ in
                out.write(data)
                frames += 1; bytes += data.count
                if isKey { keyframes += 1 }
            }
        } catch {
            fail("captura falhou: \(error)\n\(captureHelp)")
        }
        cleanup.append { await session.stop(); try? out.close() }
        print("gravando display \(displayID) em \(w)x\(h) para \(path). Ctrl-C para parar.")
        let stats = DispatchSource.makeTimerSource(queue: .main)
        stats.schedule(deadline: .now() + 1, repeating: 1)
        stats.setEventHandler { print("frames \(frames)  keyframes \(keyframes)  \(bytes / 1024) KiB") }
        stats.resume()
        cleanup.append { stats.cancel() }
    }

default:
    fail(usage)
}

if command == "serve" {
    NSApplication.shared.setActivationPolicy(.accessory) // só o ícone na barra de menu, sem Dock
    NSApplication.shared.run()
} else {
    dispatchMain()
}
