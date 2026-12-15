package app.droiddock

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.net.wifi.WifiManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.util.Base64
import android.util.DisplayMetrics
import android.view.Gravity
import android.view.KeyEvent
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.WindowManager
import android.text.InputType
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import app.droiddock.input.TouchGestures
import app.droiddock.net.Connection
import app.droiddock.net.Discovery
import kotlin.math.roundToInt

private const val WRAP = android.view.ViewGroup.LayoutParams.WRAP_CONTENT
private const val USB_HOST = "127.0.0.1"

class MainActivity : Activity(), SurfaceHolder.Callback {
    private lateinit var surface: SurfaceView
    private lateinit var panel: LinearLayout
    private lateinit var status: TextView
    private lateinit var buttons: LinearLayout
    private lateinit var hostField: EditText
    private lateinit var discovery: Discovery
    private val prefs by lazy { getSharedPreferences("droiddock", MODE_PRIVATE) }
    /** 127.0.0.1 = USB; um IP = Wi-Fi. */
    private var host = USB_HOST
    /** No Wi-Fi, desliga a economia de energia do rádio enquanto conectado (ela segura pacotes). */
    private val wifiLock by lazy {
        @Suppress("DEPRECATION") // HIGH_PERF só abaixo do Android 10
        val mode = if (Build.VERSION.SDK_INT >= 29) WifiManager.WIFI_MODE_FULL_LOW_LATENCY else WifiManager.WIFI_MODE_FULL_HIGH_PERF
        (applicationContext.getSystemService(WIFI_SERVICE) as WifiManager).createWifiLock(mode, "droiddock")
            .apply { setReferenceCounted(false) }
    }
    private lateinit var statsView: TextView
    /** Botão flutuante: troca entre a tela estendida e a principal do Mac. */
    private lateinit var switchButton: TextView
    private var showingMain = false
    private val clipboard by lazy { getSystemService(CLIPBOARD_SERVICE) as ClipboardManager }
    /** Último texto igual nos dois lados: não manda de volta o que acabou de chegar do Mac. */
    private var syncedClip: String? = null
    private var connection: Connection? = null
    private var wantConnected = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 28) {
            window.attributes.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }

        surface = SurfaceView(this)
        surface.holder.addCallback(this)
        val gestures = TouchGestures(this) { kind, x, y -> connection?.sendTouch(kind, x, y) }
        surface.setOnTouchListener { v, e ->
            gestures.onTouch(e, v.width, v.height)
            true
        }
        status = TextView(this).apply {
            text = "Abra o DroidDock no Mac. Pelo cabo: Conectar por USB. Pela rede: pareie uma vez pelo USB e use o Wi-Fi."
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(32, 0, 32, 16)
        }
        hostField = EditText(this).apply {
            hint = "IP do Mac (achado sozinho na rede)"
            setText(prefs.getString("host", ""))
            setTextColor(Color.WHITE)
            setHintTextColor(Color.GRAY)
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            minEms = 10
        }
        fun connectButton(label: String, target: () -> String?) = Button(this).apply {
            text = label
            setOnClickListener {
                host = target() ?: return@setOnClickListener
                wantConnected = true
                buttons.visibility = View.GONE
                immersive()
                if (surface.holder.surface.isValid) startConnection(surface.holder)
            }
        }
        buttons = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            addView(connectButton("Conectar por USB") { USB_HOST })
            addView(hostField)
            addView(connectButton("Conectar por Wi-Fi") {
                hostField.text.toString().trim().ifEmpty {
                    status.text = "Digite o IP do Mac, ou espere ele ser achado na rede."
                    null
                }?.also { prefs.edit().putString("host", it).apply() }
            })
        }
        clipboard.addPrimaryClipChangedListener { sendClipboardToMac() }
        discovery = Discovery(this) { name, ip ->
            runOnUiThread {
                if (hostField.text.isEmpty()) hostField.setText(ip)
                if (connection == null) status.text = "Mac achado na rede: $name ($ip)."
            }
        }
        // Sobreposição de latência: liga e desliga no botão de volume +.
        statsView = TextView(this).apply {
            setTextColor(Color.WHITE)
            setBackgroundColor(0x99000000.toInt())
            setPadding(16, 8, 16, 8)
            visibility = View.GONE
        }
        switchButton = TextView(this).apply {
            setTextColor(Color.WHITE)
            setBackgroundColor(0x66000000)
            setPadding(24, 12, 24, 12)
            visibility = View.GONE
            setOnClickListener { connection?.showMainDisplay(!showingMain) }
        }
        panel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            addView(status)
            addView(buttons)
        }
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(surface)
            addView(panel)
            addView(statsView, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.START))
            addView(switchButton, FrameLayout.LayoutParams(WRAP, WRAP, Gravity.TOP or Gravity.END))
        })
    }

    /**
     * Manda ao Mac o que foi copiado no celular desde a última vez. O Android 10+ só deixa ler a área de
     * transferência com o app em foco, por isso roda ao ganhar foco, ao conectar e quando ela muda aqui dentro.
     * O horário da cópia (salvo) diz se é cópia nova, sem ler o texto à toa (Android 12+ avisa cada leitura).
     */
    private fun sendClipboardToMac() {
        val desc = clipboard.primaryClipDescription ?: return
        val last = prefs.getLong("clipStamp", -1)
        if (desc.timestamp == last) return
        if (last == -1L) return rememberClip(desc.timestamp) // app recém-instalado: não manda uma cópia antiga
        val c = connection ?: return // manda ao conectar
        if (!desc.hasMimeType("text/*")) return rememberClip(desc.timestamp)
        val text = clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(this)?.toString()
        if (text.isNullOrEmpty() || text == syncedClip || text.toByteArray().size > Connection.MAX_CLIPBOARD) {
            return rememberClip(desc.timestamp)
        }
        if (!c.sendClipboard(text)) return // ainda conectando: tenta de novo quando o Mac aceitar
        syncedClip = text
        rememberClip(desc.timestamp)
    }

    private fun rememberClip(stamp: Long) = prefs.edit().putLong("clipStamp", stamp).apply()

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) sendClipboardToMac()
    }

    override fun onResume() {
        super.onResume()
        discovery.start()
    }

    override fun onPause() {
        super.onPause()
        discovery.stop()
    }

    // A conexão vive enquanto a Surface existe (tela apagada ou app em segundo plano = desconecta).
    override fun surfaceCreated(holder: SurfaceHolder) {
        if (wantConnected) {
            immersive()
            startConnection(holder)
        }
    }

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}

    override fun surfaceDestroyed(holder: SurfaceHolder) = stopConnection()

    private fun stopConnection() {
        connection?.stop()
        connection = null
        if (wifiLock.isHeld) wifiLock.release()
    }

    @Suppress("DEPRECATION") // getRealMetrics/refreshRate funcionam do API 26 ao atual
    private fun startConnection(holder: SurfaceHolder) {
        if (connection != null) return
        val (w, h, hz) = windowManager.defaultDisplay.let { d ->
            val m = DisplayMetrics().also { d.getRealMetrics(it) }
            // Deitado: o lado maior é a largura.
            Triple(maxOf(m.widthPixels, m.heightPixels), minOf(m.widthPixels, m.heightPixels), d.refreshRate.roundToInt())
        }
        if (host != USB_HOST) wifiLock.acquire()
        val token = prefs.getString("token", null)?.let { Base64.decode(it, Base64.NO_WRAP) }
        connection = Connection(host, token, holder.surface, w, h, hz,
            onStatus = { text, streaming ->
                runOnUiThread {
                    status.text = text
                    panel.visibility = if (streaming) View.GONE else View.VISIBLE
                    switchButton.visibility = if (streaming) View.VISIBLE else View.GONE
                }
            },
            onConfig = { vw, vh, main -> runOnUiThread { showVideo(vw, vh, main); sendClipboardToMac() } },
            onReplaced = { text -> runOnUiThread { disconnect(text) } },
            onClipboard = { text ->
                runOnUiThread {
                    syncedClip = text
                    clipboard.setPrimaryClip(ClipData.newPlainText("Mac", text))
                    clipboard.primaryClipDescription?.let { rememberClip(it.timestamp) }
                }
            },
            onStats = { text -> runOnUiThread { statsView.text = text } },
            onPaired = { t -> prefs.edit().putString("token", Base64.encodeToString(t, Base64.NO_WRAP)).apply() },
        ).also { it.start() }
    }

    /** Encaixa o vídeo no celular sem esticar (a tela principal do Mac tem outro formato) e ajusta o botão. */
    private fun showVideo(videoW: Int, videoH: Int, main: Boolean) {
        showingMain = main
        switchButton.text = if (main) "⇄ Tela estendida" else "⇄ Tela principal"
        val parent = surface.parent as View
        val scale = minOf(parent.width.toFloat() / videoW, parent.height.toFloat() / videoH)
        surface.layoutParams = FrameLayout.LayoutParams(
            (videoW * scale).roundToInt(), (videoH * scale).roundToInt(), Gravity.CENTER)
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        if (keyCode != KeyEvent.KEYCODE_VOLUME_UP) return super.onKeyDown(keyCode, event)
        statsView.visibility = if (statsView.visibility == View.VISIBLE) View.GONE else View.VISIBLE
        return true
    }

    // Voltar com a conexão aberta: desconecta e mostra os botões de novo (em vez de fechar o app).
    @Deprecated("API de Activity sem AndroidX")
    override fun onBackPressed() {
        if (!wantConnected) return super.onBackPressed()
        disconnect("Desconectado.")
    }

    private fun disconnect(message: String) {
        wantConnected = false
        stopConnection()
        buttons.visibility = View.VISIBLE
        panel.visibility = View.VISIBLE
        switchButton.visibility = View.GONE
        status.text = message
    }

    @Suppress("DEPRECATION") // flags antigas funcionam do API 26 ao atual
    private fun immersive() {
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE
    }
}
