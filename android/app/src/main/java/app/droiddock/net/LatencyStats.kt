package app.droiddock.net

import android.os.SystemClock

/**
 * Atraso por frame em relação ao momento da captura no Mac.
 * O relógio do Mac é estimado pelo PING/PONG: offset = mac - (envio + RTT/2), usando o PONG de menor RTT
 * (o mais preciso). No USB o RTT é ~1 ms, então o erro do offset fica abaixo de 1 ms.
 */
class LatencyStats {
    private var offsetUs = 0L
    private var bestRttUs = Long.MAX_VALUE
    private var lastRttUs = 0L

    private val arrival = Window()
    private val decoded = Window()
    private var windowStart = SystemClock.elapsedRealtime()
    private var droppedCount = 0

    fun nowUs() = SystemClock.elapsedRealtimeNanos() / 1000

    @Synchronized fun onPong(sentUs: Long, macUs: Long) {
        val rtt = nowUs() - sentUs
        lastRttUs = rtt
        if (rtt <= bestRttUs) {
            bestRttUs = rtt
            offsetUs = macUs - (sentUs + rtt / 2)
        }
    }

    @Synchronized fun dropped() { droppedCount++ }

    /** Frame chegou pela rede: captura + codificação + transporte. */
    @Synchronized fun onArrival(macTimestampUs: Long) = arrival.add(nowUs() + offsetUs - macTimestampUs)

    /** Frame saiu do decoder e foi mandado para a tela (falta só o vsync, até ~16 ms). */
    @Synchronized fun onDecoded(macTimestampUs: Long) = decoded.add(nowUs() + offsetUs - macTimestampUs)

    /** Resumo do último segundo, ou null se ainda não fechou um segundo. */
    @Synchronized fun summary(): String? {
        val now = SystemClock.elapsedRealtime()
        if (now - windowStart < 1000 || bestRttUs == Long.MAX_VALUE) return null
        val text = "%d fps | chegada %s | decodificado %s | RTT %.1f ms | descartados %d".format(
            decoded.count, arrival, decoded, lastRttUs / 1000.0, droppedCount)
        arrival.reset(); decoded.reset(); droppedCount = 0
        windowStart = now
        return text
    }

    private class Window {
        var count = 0
        private var sum = 0L
        private var max = 0L
        fun add(us: Long) { count++; sum += us; if (us > max) max = us }
        fun reset() { count = 0; sum = 0; max = 0 }
        override fun toString() =
            if (count == 0) "-" else "%.0f ms (máx %.0f)".format(sum / count / 1000.0, max / 1000.0)
    }
}
