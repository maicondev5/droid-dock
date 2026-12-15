import Foundation

/// Usa o adb só para listar aparelhos e fazer `reverse` (regra da spec).
final class ADB {
    private let path: String
    private var reversed = Set<String>()
    private var lastWarning = ""
    private var timer: DispatchSourceTimer?

    init?() {
        let pathDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let candidates = pathDirs.map { $0 + "/adb" } + [
            "/opt/homebrew/bin/adb", "/usr/local/bin/adb",
            NSHomeDirectory() + "/Library/Android/sdk/platform-tools/adb",
        ]
        guard let adb = candidates.first(where: FileManager.default.isExecutableFile) else { return nil }
        path = adb
    }

    /// A cada 2 s procura aparelhos novos e liga o reverse da porta neles.
    func watch(port: UInt16) {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "droiddock.adb"))
        t.schedule(deadline: .now(), repeating: 2)
        t.setEventHandler { [weak self] in self?.poll(port: port) }
        t.resume()
        timer = t
    }

    private func poll(port: UInt16) {
        let lines = run(["devices"]).split(separator: "\n").dropFirst()
        let devices = lines.map { $0.split(separator: "\t").map(String.init) }.filter { $0.count == 2 }
        var warning = devices.isEmpty ? "nenhum Android no USB. Ligue o cabo e a Depuração USB." : ""
        if devices.contains(where: { $0[1] == "unauthorized" }) {
            warning = "Android sem autorização: aceite o aviso \"Permitir depuração USB\" no celular."
        }
        if warning != lastWarning, !warning.isEmpty { print(warning) }
        lastWarning = warning

        let online = Set(devices.filter { $0[1] == "device" }.map { $0[0] })
        for serial in online.subtracting(reversed) {
            let out = run(["-s", serial, "reverse", "tcp:\(port)", "tcp:\(port)"])
            print("adb reverse tcp:\(port) ligado em \(serial)\(out.isEmpty ? "" : " (\(out.trimmingCharacters(in: .whitespacesAndNewlines)))")")
        }
        reversed = online // aparelho que saiu e voltou ganha reverse de novo
    }

    private func run(_ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
