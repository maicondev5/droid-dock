package app.droiddock.decode

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.view.Surface
import java.nio.ByteBuffer

/**
 * H.264 direto na Surface. A entrada é chamada pela thread de rede (dedicada);
 * a saída roda numa thread própria e mostra cada frame assim que sai, sem fila.
 */
class Decoder(
    private val surface: Surface,
    private val width: Int,
    private val height: Int,
    /** Chamado a cada frame mandado para a tela, com o timestamp do Mac. */
    private val onFrame: (Long) -> Unit,
) {
    private var codec: MediaCodec? = null
    private var output: Thread? = null
    private var waitingKeyframe = true
    @Volatile private var running = true

    /** Decodifica um frame Annex B de `data[offset..]`. Devolve false quando descartou e precisa de keyframe. */
    fun feed(data: ByteArray, offset: Int, timestampUs: Long, keyframe: Boolean): Boolean {
        if (waitingKeyframe && !keyframe) return true // keyframe já pedido; P-frame sem referência só suja a tela
        val c = codec ?: start(data.copyOfRange(offset, data.size)) ?: return false
        val index = c.dequeueInputBuffer(100_000)
        if (index < 0) {
            // ponytail: decoder engasgado descarta e pede keyframe; política de descarte fina é fase 2.
            waitingKeyframe = true
            return false
        }
        val size = data.size - offset
        c.getInputBuffer(index)!!.put(data, offset, size)
        c.queueInputBuffer(index, 0, size, timestampUs, 0)
        waitingKeyframe = false
        return true
    }

    private fun start(keyframe: ByteArray): MediaCodec? {
        val sps = AnnexB.firstNal(keyframe, 7) ?: return null
        val pps = AnnexB.firstNal(keyframe, 8) ?: return null
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height)
        format.setByteBuffer("csd-0", ByteBuffer.wrap(sps))
        format.setByteBuffer("csd-1", ByteBuffer.wrap(pps))
        if (Build.VERSION.SDK_INT >= 30) format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
        // Qualcomm antes do Android 11: sem isso o decoder segura ~16 frames (~300 ms) esperando reordenação.
        // Chave desconhecida é ignorada nos outros fabricantes.
        format.setInteger("vendor.qti-ext-dec-low-latency.enable", 1)
        format.setInteger("vendor.qti-ext-dec-picture-order.enable", 1)

        val c = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        c.configure(format, surface, null, 0)
        c.start()
        codec = c
        output = Thread({ render(c) }, "droiddock-render").also { it.start() }
        return c
    }

    private fun render(c: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        while (running) {
            val index = try {
                c.dequeueOutputBuffer(info, 10_000)
            } catch (e: IllegalStateException) {
                return
            }
            if (index >= 0) {
                c.releaseOutputBuffer(index, true)
                onFrame(info.presentationTimeUs)
            }
        }
    }

    fun release() {
        running = false
        // Interrompido (ex.: usuário voltou): libera o codec mesmo assim, senão ele fica preso à Surface
        // e o próximo configure falha com IllegalArgumentException.
        try {
            output?.join()
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
        }
        codec?.run { stop(); release() }
        codec = null
    }
}
