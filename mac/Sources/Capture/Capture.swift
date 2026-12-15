import ScreenCaptureKit

/// Captura um display com ScreenCaptureKit e entrega cada frame novo (sem fila longa).
/// Tela parada = nenhum frame; o Android mantém o último.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?
    private var stream: SCStream?

    /// Pede a permissão de Gravação de Tela na primeira vez (macOS mostra o aviso).
    func start(displayID: CGDirectDisplayID, width: Int, height: Int, queue: DispatchQueue) async throws {
        let display = try await Self.findDisplay(displayID)
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 3
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange // formato nativo do encoder
        config.showsCursor = true

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        try? await stream?.stopCapture()
        stream = nil
    }

    /// Uma tela virtual recém-criada demora um pouco para aparecer no ScreenCaptureKit.
    private static func findDisplay(_ id: CGDirectDisplayID) async throws -> SCDisplay {
        for _ in 0..<30 {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            if let d = content.displays.first(where: { $0.displayID == id }) { return d }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw CaptureError.displayNotFound(id)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let pixels = CMSampleBufferGetImageBuffer(sample)
        else { return }
        onFrame?(pixels, CMSampleBufferGetPresentationTimeStamp(sample))
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        print("captura parou: \(error.localizedDescription)")
    }
}

enum CaptureError: Error, CustomStringConvertible {
    case displayNotFound(CGDirectDisplayID)
    var description: String {
        switch self {
        case .displayNotFound(let id): "display \(id) não apareceu no ScreenCaptureKit"
        }
    }
}
