package app.droiddock.decode

import org.junit.Assert.assertArrayEquals
import org.junit.Test

class AnnexBTest {
    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    private val sps = bytes(0, 0, 0, 1, 0x67, 0xAA)
    private val pps = bytes(0, 0, 0, 1, 0x68, 0xBB)
    private val idr = bytes(0, 0, 1, 0x65, 0xCC, 0xDD) // start code de 3 bytes
    private val stream = sps + pps + idr

    @Test fun achaSpsEPps() {
        assertArrayEquals(sps, AnnexB.firstNal(stream, 7))
        assertArrayEquals(pps, AnnexB.firstNal(stream, 8))
    }
}
