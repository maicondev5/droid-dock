package app.droiddock.net

import android.util.Log
import android.view.Surface
import app.droiddock.decode.Decoder
import java.io.BufferedInputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.EOFException
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * Cliente TCP do protocolo (ver protocol.md). No USB conecta em 127.0.0.1, que o
 * `adb reverse` do Mac leva até o servidor. Se cair, tenta de novo a cada 1 s.
 */
class Connection(
    /** 127.0.0.1 = USB (adb reverse); um IP = Wi-Fi. */
    private val host: String,
    /** Código de pareamento recebido pelo USB; o Mac exige no Wi-Fi. */
    private val token: ByteArray?,
    private val surface: Surface,
    private val width: Int,
    private val height: Int,
    private val refreshRate: Int,
    /** (texto, transmitindo) */
    private val onStatus: (String, Boolean) -> Unit,
    /** Resumo de latência a cada segundo (sobreposição). */
    private val onStats: (String) -> Unit,
    /** O Mac mandou o código de pareamento (só pelo USB). */
    private val onPaired: (ByteArray) -> Unit,
    /** CONFIG: tamanho do vídeo e se é a tela principal do Mac (true) ou a estendida (false). */
    private val onConfig: (width: Int, height: Int, mainDisplay: Boolean) -> Unit,
    /** Texto copiado no Mac. */
    private val onClipboard: (String) -> Unit,
    /** Outro aparelho tomou o lugar desta conexão no Mac: parou de reconectar. */
    private val onReplaced: (String) -> Unit,
) {
    /** O Mac aceitou esta conexão (chegou CONFIG). Antes disso, cair é "o Mac não respondeu". */
    @Volatile private var accepted = false
    private val usb = host == "127.0.0.1"
    /** Motivo de recusa mandado pelo Mac (ERROR); fica na tela em vez do erro genérico. */
    @Volatile private var rejected: String? = null

    @Volatile private var running = true
    @Volatile private var socket: Socket? = null
    @Volatile private var out: DataOutputStream? = null
    private val thread = Thread(::loop, "droiddock-net")
    /** Toque e botões vêm da thread da interface, onde o Android proíbe rede: escreve numa thread própria. */
    private val uiWriter = Executors.newSingleThreadExecutor()

    fun start() = thread.start()

    fun stop() {
        running = false
        socket?.close()
        thread.interrupt()
        thread.join()
        uiWriter.shutdownNow()
    }

    /** TOUCH: tipo (ver input/TouchGestures), x e y de 0 a 1. Sem conexão, descarta. */
    fun sendTouch(kind: Int, x: Float, y: Float) {
        post(TOUCH, ByteBuffer.allocate(9).put(kind.toByte()).putFloat(x).putFloat(y).array())
    }

    /** Pede ao Mac para mostrar a tela principal (true) ou a estendida (false). */
    fun showMainDisplay(main: Boolean) = post(SWITCH, byteArrayOf(if (main) 1 else 0))

    /** Manda um texto copiado no celular. false = o Mac ainda não aceitou a conexão; tente depois. */
    fun sendClipboard(text: String): Boolean {
        if (!accepted) return false
        post(CLIPBOARD, text.toByteArray(Charsets.UTF_8))
        return true
    }

    private fun post(type: Int, payload: ByteArray) {
        uiWriter.execute {
            try {
                out?.let { write(it, type, payload) }
            } catch (e: Exception) {
                // conexão caiu; a thread de rede já reconecta
            }
        }
    }

    private fun write(out: DataOutputStream, type: Int, payload: ByteArray) = synchronized(out) {
        out.writeByte(type)
        out.writeInt(payload.size)
        out.write(payload)
        out.flush()
    }

    private fun loop() {
        while (running) {
            try {
                session()
            } catch (e: Exception) {
                val replaced = rejected
                if (accepted && replaced != null) { // ERROR depois de aceito = outro aparelho conectou
                    if (running) onReplaced(replaced)
                    return
                }
                if (running && accepted) Log.w("DroidDock", "conexão caiu", e)
                // EOF antes do CONFIG: no USB o adb aceita a conexão mesmo sem nada do lado do Mac.
                val reason = if (e is EOFException && !accepted) "o Mac não respondeu" else (e.message ?: e.javaClass.simpleName)
                if (running) onStatus(rejected ?: (
                    "sem conexão com o Mac: $reason\n" +
                        (if (usb) "Abra o DroidDock no Mac e confira o cabo." else "Abra o DroidDock no Mac e confira se os dois estão no mesmo Wi-Fi ($host).") +
                        " Tentando de novo…"), false)
            }
            try {
                Thread.sleep(1000)
            } catch (e: InterruptedException) {
                return
            }
        }
    }

    private fun session() {
        accepted = false
        Socket().use { s ->
            socket = s
            s.tcpNoDelay = true
            s.connect(InetSocketAddress(host, PORT), 2000)
            val input = DataInputStream(BufferedInputStream(s.getInputStream(), 1 shl 16))
            val out = DataOutputStream(s.getOutputStream())
            fun send(type: Int, payload: ByteArray = ByteArray(0)) = write(out, type, payload)
            val stats = LatencyStats()
            // PING a cada 1 s: mede o RTT e acerta o relógio do Mac para calcular o atraso dos frames.
            val pinger = Thread({
                try {
                    while (!s.isClosed) {
                        send(PING, ByteBuffer.allocate(8).putLong(stats.nowUs()).array())
                        Thread.sleep(1000)
                    }
                } catch (e: Exception) {
                    // socket fechou ou thread interrompida: acaba junto com a sessão
                }
            }, "droiddock-ping")

            val pairing = token ?: ByteArray(0)
            val hello = ByteBuffer.allocate(13 + pairing.size).putInt(width).putInt(height).putInt(refreshRate)
                .put(CODEC_H264).put(pairing).array()
            send(HELLO, hello)
            send(KEYFRAME_REQ) // ao (re)conectar
            pinger.start()
            this.out = out
            var streaming = false
            // Vários frames já esperando na fila (ex.: o Wi-Fi engasgou e soltou tudo de uma vez):
            // descarta até um keyframe em dia em vez de decodificar a fila velha, que o decoder
            // (~60 fps, quase o mesmo ritmo do Mac) levaria segundos para alcançar.
            var skipping = false
            var avgFrameBytes = 0.0

            var decoder: Decoder? = null
            try {
                while (running) {
                    val type = input.readUnsignedByte()
                    val length = input.readInt()
                    require(length in 0..(32 shl 20)) { "mensagem inválida ($length bytes)" }
                    val payload = ByteArray(length)
                    input.readFully(payload)
                    when (type) {
                        CONFIG -> {
                            rejected = null // o Mac aceitou
                            if (!accepted) onStatus("conectado por ${if (usb) "USB" else "Wi-Fi"}, esperando vídeo do Mac…", false)
                            accepted = true
                            val b = ByteBuffer.wrap(payload)
                            val w = b.int
                            val h = b.int
                            b.get() // codec: só H.264 por enquanto
                            onConfig(w, h, b.hasRemaining() && b.get().toInt() == 1)
                            decoder?.release()
                            decoder = Decoder(surface, w, h) { ts ->
                                stats.onDecoded(ts)
                                if (!streaming) { streaming = true; onStatus("", true) }
                            }
                        }
                        VIDEO -> {
                            val b = ByteBuffer.wrap(payload)
                            val timestampUs = b.long
                            val keyframe = (b.get().toInt() and 1) == 1
                            stats.onArrival(timestampUs)
                            avgFrameBytes = if (avgFrameBytes == 0.0) length.toDouble() else avgFrameBytes * 0.95 + length * 0.05
                            val behind = input.available() > BEHIND_FRAMES * avgFrameBytes
                            if (behind && !skipping) send(KEYFRAME_REQ)
                            if (skipping || behind) {
                                skipping = !keyframe || behind
                                if (skipping) {
                                    stats.dropped()
                                    if (keyframe) send(KEYFRAME_REQ) // keyframe já velho: pede outro
                                    continue
                                }
                            }
                            if (decoder?.feed(payload, 9, timestampUs, keyframe) == false) send(KEYFRAME_REQ)
                        }
                        PAIR -> onPaired(payload)
                        ERROR -> rejected = String(payload)
                        CLIPBOARD -> if (length <= MAX_CLIPBOARD) onClipboard(String(payload, Charsets.UTF_8))
                        PONG -> {
                            val b = ByteBuffer.wrap(payload)
                            stats.onPong(b.long, b.long)
                        }
                    }
                    stats.summary()?.let {
                        Log.i("DroidDock", it)
                        onStats(it)
                    }
                }
            } finally {
                this.out = null
                pinger.interrupt()
                decoder?.release()
            }
        }
    }

    companion object {
        const val PORT = 27200
        const val HELLO = 1
        const val CONFIG = 2
        const val VIDEO = 3
        const val KEYFRAME_REQ = 4
        const val TOUCH = 5
        const val PING = 6
        const val PONG = 7
        const val PAIR = 8
        const val ERROR = 9
        const val SWITCH = 10
        const val CLIPBOARD = 11
        /** Maior texto copiado que vai de um lado para o outro (bytes UTF-8), igual ao do Mac. */
        const val MAX_CLIPBOARD = 1 shl 20
        const val CODEC_H264: Byte = 1
        /** Com mais que isso de frames (em bytes médios) esperando no socket, descarta até um keyframe. */
        const val BEHIND_FRAMES = 4
    }
}
