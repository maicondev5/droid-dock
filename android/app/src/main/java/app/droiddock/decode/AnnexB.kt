package app.droiddock.decode

/** Fluxo H.264 Annex B (NALs separadas por 00 00 01 / 00 00 00 01). Cada pedaço mantém o start code. */
object AnnexB {
    /** Posição do primeiro byte de cada start code. */
    fun nalStarts(d: ByteArray): List<Int> {
        val starts = ArrayList<Int>()
        var i = 0
        while (i + 3 <= d.size) {
            if (d[i] == 0.toByte() && d[i + 1] == 0.toByte() && d[i + 2] == 1.toByte()) {
                starts.add(if (i > 0 && d[i - 1] == 0.toByte()) i - 1 else i)
                i += 3
            } else i++
        }
        return starts
    }

    fun nalType(d: ByteArray, start: Int): Int =
        d[if (d[start + 2] == 1.toByte()) start + 3 else start + 4].toInt() and 0x1F

    /** Primeira NAL do tipo pedido (7 = SPS, 8 = PPS), com start code. */
    fun firstNal(d: ByteArray, type: Int): ByteArray? {
        val starts = nalStarts(d) + d.size
        for (k in 0 until starts.size - 1) {
            if (nalType(d, starts[k]) == type) return d.copyOfRange(starts[k], starts[k + 1])
        }
        return null
    }
}
