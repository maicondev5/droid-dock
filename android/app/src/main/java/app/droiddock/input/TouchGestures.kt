package app.droiddock.input

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.view.MotionEvent
import android.view.ViewConfiguration
import kotlin.math.hypot

/**
 * Toque vira mouse: 1 dedo = mouse (toque = clique, arrastar = arrastar), 2 dedos = rolagem,
 * toque longo parado = clique direito. Coordenadas normalizadas de 0 a 1.
 * O "apertar" só é mandado quando o dedo anda ou solta, para o toque longo não virar clique esquerdo.
 */
class TouchGestures(context: Context, private val send: (kind: Int, x: Float, y: Float) -> Unit) {
    private enum class Mode { PENDING, DRAG, SCROLL, DONE }

    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val longPressMs = ViewConfiguration.getLongPressTimeout().toLong()
    private val handler = Handler(Looper.getMainLooper())
    private var mode = Mode.DONE
    private var w = 1f
    private var h = 1f
    private var downX = 0f
    private var downY = 0f
    private var lastX = 0f
    private var lastY = 0f

    private val rightClick = Runnable {
        if (mode == Mode.PENDING) {
            send(RIGHT_CLICK, downX / w, downY / h)
            mode = Mode.DONE
        }
    }

    fun onTouch(e: MotionEvent, width: Int, height: Int) {
        w = width.toFloat()
        h = height.toFloat()
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = e.x; downY = e.y; lastX = e.x; lastY = e.y
                mode = Mode.PENDING
                send(MOVE, e.x / w, e.y / h) // o cursor vai para onde o dedo tocou
                handler.postDelayed(rightClick, longPressMs)
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                handler.removeCallbacks(rightClick)
                if (mode == Mode.DRAG) send(UP, lastX / w, lastY / h)
                mode = Mode.SCROLL
                lastX = centerX(e); lastY = centerY(e)
            }
            MotionEvent.ACTION_MOVE -> when (mode) {
                Mode.PENDING -> if (hypot(e.x - downX, e.y - downY) > slop) {
                    handler.removeCallbacks(rightClick)
                    send(DOWN, downX / w, downY / h)
                    send(MOVE, e.x / w, e.y / h)
                    mode = Mode.DRAG
                    lastX = e.x; lastY = e.y
                }
                Mode.DRAG -> {
                    send(MOVE, e.x / w, e.y / h)
                    lastX = e.x; lastY = e.y
                }
                Mode.SCROLL -> if (e.pointerCount >= 2) {
                    val cx = centerX(e)
                    val cy = centerY(e)
                    send(SCROLL, (cx - lastX) / w, (cy - lastY) / h)
                    lastX = cx; lastY = cy
                }
                Mode.DONE -> {}
            }
            // Um dos dois dedos saiu: acaba a rolagem (o centro pularia para o dedo que ficou).
            MotionEvent.ACTION_POINTER_UP -> if (mode == Mode.SCROLL) mode = Mode.DONE
            MotionEvent.ACTION_UP -> {
                handler.removeCallbacks(rightClick)
                when (mode) {
                    Mode.PENDING -> {
                        send(DOWN, downX / w, downY / h)
                        send(UP, downX / w, downY / h)
                    }
                    Mode.DRAG -> send(UP, e.x / w, e.y / h)
                    else -> {}
                }
                mode = Mode.DONE
            }
            MotionEvent.ACTION_CANCEL -> {
                handler.removeCallbacks(rightClick)
                if (mode == Mode.DRAG) send(UP, lastX / w, lastY / h)
                mode = Mode.DONE
            }
        }
    }

    private fun centerX(e: MotionEvent) = (e.getX(0) + e.getX(1)) / 2
    private fun centerY(e: MotionEvent) = (e.getY(0) + e.getY(1)) / 2

    companion object {
        // Mesmos códigos do protocolo (protocol.md, TOUCH).
        const val DOWN = 0
        const val MOVE = 1
        const val UP = 2
        const val SCROLL = 3
        const val RIGHT_CLICK = 4
    }
}
