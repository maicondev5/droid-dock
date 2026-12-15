import Foundation

/// Formato em protocol.md: tipo (1) | tamanho (4, big-endian) | conteúdo.
enum MessageType: UInt8 {
    case hello = 1, config, video, keyframeRequest, touch, ping, pong, pair, error, switchDisplay, clipboard
}

enum Message {
    static let port: UInt16 = 27200
    /// Maior texto copiado que vai de um lado para o outro (bytes UTF-8).
    static let maxClipboard = 1 << 20

    static func frame(_ type: MessageType, _ payload: Data) -> Data {
        var out = Data([type.rawValue])
        out.appendBE(UInt32(payload.count))
        return out + payload
    }

    /// `mainDisplay`: o vídeo é a tela principal do Mac (espelhada) em vez da tela virtual.
    static func config(width: Int, height: Int, mainDisplay: Bool) -> Data {
        var p = Data()
        p.appendBE(UInt32(width)); p.appendBE(UInt32(height)); p.append(0) // 0 = H.264
        p.append(mainDisplay ? 1 : 0)
        return frame(.config, p)
    }

    static func video(_ nal: Data, timestampUs: UInt64, keyframe: Bool) -> Data {
        var p = Data(capacity: nal.count + 9)
        p.appendBE(timestampUs); p.append(keyframe ? 1 : 0)
        return frame(.video, p + nal)
    }

    /// PONG = o conteúdo do PING (relógio do Android) + relógio do Mac em µs.
    static func pong(ping: Data, macTimeUs: UInt64) -> Data {
        var p = Data(ping.prefix(8))
        p.appendBE(macTimeUs)
        return frame(.pong, p)
    }

    /// `token`: código de pareamento (16 bytes) ou vazio se o celular ainda não pareou.
    struct Hello { let width: Int, height: Int, refreshRate: Int, codecs: UInt8, token: Data }

    static func parseHello(_ p: Data) -> Hello? {
        guard p.count >= 13 else { return nil }
        let b = [UInt8](p)
        func u32(_ i: Int) -> Int { Int(b[i]) << 24 | Int(b[i + 1]) << 16 | Int(b[i + 2]) << 8 | Int(b[i + 3]) }
        return Hello(width: u32(0), height: u32(4), refreshRate: u32(8), codecs: b[12], token: Data(b.dropFirst(13)))
    }
}

extension Data {
    mutating func appendBE<T: FixedWidthInteger>(_ v: T) {
        Swift.withUnsafeBytes(of: v.bigEndian) { append(contentsOf: $0) }
    }
}
