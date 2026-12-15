import Foundation
import Network

/// Servidor TCP na porta do protocolo, em todas as interfaces: USB chega por 127.0.0.1 (adb reverse),
/// Wi-Fi pelo IP da rede (anunciado por mDNS). Uma conexão só vira a ativa depois de um HELLO aceito
/// por `authorize`; assim um aparelho estranho na rede não derruba nem controla a sessão.
final class Server {
    /// Mensagens da conexão ativa (inclusive o HELLO que a ativou).
    var onMessage: ((MessageType, Data) -> Void)?
    var onDisconnect: (() -> Void)?
    /// HELLO de uma conexão nova: nil aceita; um texto recusa (vai para o Android como ERROR).
    var authorize: ((_ hello: Data, _ isLocal: Bool) -> String?)?
    /// Muda a cada troca de conexão ativa; serve para descartar trabalho de uma conexão que já caiu.
    private(set) var generation = 0
    /// "USB" ou "Wi-Fi <ip>", da conexão ativa.
    private(set) var peer = ""
    private let listener: NWListener
    private let queue: DispatchQueue
    private var active: NWConnection?

    init(port: UInt16, queue: DispatchQueue, serviceName: String) throws {
        self.queue = queue
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        listener.service = NWListener.Service(name: serviceName, type: "_droiddock._tcp")
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state { log("servidor parou: \(error)"); exit(1) }
        }
        listener.newConnectionHandler = { [weak self] c in self?.accept(c) }
        listener.start(queue: queue)
    }

    func send(_ data: Data) {
        // ponytail: sem limite de fila de envio; no USB não acumula. Descartar frames se o Wi-Fi acumular.
        active?.send(content: data, completion: .contentProcessed { _ in })
    }

    private func accept(_ c: NWConnection) {
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, self.active === c else { return }
            switch state {
            case .failed, .cancelled:
                self.active = nil
                self.generation += 1
                self.onDisconnect?()
            default: break
            }
        }
        c.start(queue: queue)
        // Sem HELLO aceito em 5 s, fecha (não deixa conexões estranhas penduradas).
        queue.asyncAfter(deadline: .now() + 5) { [weak self, weak c] in
            if let c, self?.active !== c { c.cancel() }
        }
        receive(c)
    }

    private func activate(_ c: NWConnection, hello: Data) -> Bool {
        let local = Self.isLoopback(c.endpoint)
        if let reason = authorize?(hello, local) {
            log("conexão recusada de \(c.endpoint): \(reason)")
            c.send(content: Message.frame(.error, Data(reason.utf8)), completion: .contentProcessed { _ in c.cancel() })
            return false
        }
        if let old = active, old !== c {
            active = nil // o cancel da antiga não conta como "desconectou"
            // Avisa a antiga, que para de reconectar sozinha (senão dois celulares ficam se derrubando).
            let msg = "Outro aparelho conectou no Mac. Conecte de novo para voltar a usar este."
            old.send(content: Message.frame(.error, Data(msg.utf8)), completion: .contentProcessed { _ in old.cancel() })
        }
        active = c
        generation += 1
        peer = local ? "USB" : "Wi-Fi \(Self.host(c.endpoint))"
        return true
    }

    private func receive(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 5, maximumLength: 5) { [weak self] head, _, _, _ in
            guard let self, let head, head.count == 5 else { c.cancel(); return }
            let h = [UInt8](head)
            let length = Int(h[1]) << 24 | Int(h[2]) << 16 | Int(h[3]) << 8 | Int(h[4])
            guard length <= 1 << 20 else { c.cancel(); return } // o Android só manda mensagens pequenas
            let deliver = { (payload: Data) in
                guard let type = MessageType(rawValue: h[0]) else { return self.receive(c) }
                if type == .hello, self.active !== c, !self.activate(c, hello: payload) { return }
                if self.active === c { self.onMessage?(type, payload) } // o resto só vale da conexão ativa
                self.receive(c)
            }
            if length == 0 { deliver(Data()); return }
            c.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, _ in
                guard let body, body.count == length else { c.cancel(); return }
                deliver(body)
            }
        }
    }

    private static func isLoopback(_ e: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = e else { return false }
        switch host {
        case .ipv4(let a): return a.isLoopback
        case .ipv6(let a): return a.isLoopback || (a.asIPv4?.isLoopback ?? false)
        default: return false
        }
    }

    private static func host(_ e: NWEndpoint) -> String {
        guard case .hostPort(let host, _) = e else { return "\(e)" }
        if case .ipv6(let a) = host, let v4 = a.asIPv4 { return "\(v4)" }
        return "\(host)"
    }
}
