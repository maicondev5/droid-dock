import CoreMedia
import Foundation

/// Captura + codificação de um display. Usado pelo `serve` (manda pela rede) e pelo `record` (grava em arquivo).
final class StreamSession {
    private let capture = Capture()
    private let encoder: Encoder
    private let queue: DispatchQueue
    /// Último frame capturado: reenviado como keyframe quando o Android pede e a tela está parada.
    /// ponytail: segura 1 dos 3 buffers do ScreenCaptureKit; liberar se a captura engasgar.
    private var last: CVPixelBuffer?
    /// Conta os frames capturados, para a repetição saber se veio um mais novo.
    private var generation = 0

    init(displayID: CGDirectDisplayID, width: Int, height: Int, bitrate: Int, queue: DispatchQueue,
         onFrame: @escaping (Data, Bool, UInt64) -> Void) async throws {
        self.queue = queue
        encoder = try Encoder(width: width, height: height, bitrate: bitrate)
        encoder.onFrame = onFrame
        let encoder = encoder
        capture.onFrame = { [weak self] pixels, pts in
            guard let self else { return }
            last = pixels
            generation += 1
            encoder.encode(pixels, pts: pts)
            // Decoders como o da MediaTek (Redmi Note 12) seguram o último frame até chegar o próximo:
            // com a tela quase parada (ex.: digitando) a letra só aparecia na mudança seguinte.
            // Repetir o frame uma vez, quando a tela para, empurra ele para fora; repetido sai quase vazio.
            let g = generation
            queue.asyncAfter(deadline: .now() + .milliseconds(17)) { [weak self] in
                guard let self, generation == g, let last else { return }
                encoder.encode(last, pts: CMClockGetTime(CMClockGetHostTimeClock()))
            }
        }
        try await capture.start(displayID: displayID, width: width, height: height, queue: queue)
    }

    func requestKeyframe() {
        queue.async { [self] in
            guard let last else { return } // nada capturado ainda: o primeiro frame já sai como keyframe
            encoder.encode(last, pts: CMClockGetTime(CMClockGetHostTimeClock()), forceKeyframe: true)
        }
    }

    func stop() async {
        await capture.stop()
        encoder.stop()
    }

    /// Tamanho em pixels do modo atual. Uma tela virtual recém-criada leva um instante para ter modo.
    static func pixelSize(of display: CGDirectDisplayID) async -> (Int, Int)? {
        for _ in 0..<20 {
            if let mode = CGDisplayCopyDisplayMode(display) { return (mode.pixelWidth, mode.pixelHeight) }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return nil
    }
}
