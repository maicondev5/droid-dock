package app.droiddock.net

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo

/** Acha o Mac na rede local pelo mDNS que o `droiddock serve` anuncia (_droiddock._tcp). */
class Discovery(context: Context, private val onFound: (name: String, host: String) -> Unit) {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private var running = false

    private val listener = object : NsdManager.DiscoveryListener {
        override fun onServiceFound(service: NsdServiceInfo) {
            @Suppress("DEPRECATION") // resolveService funciona do API 26 ao atual
            nsd.resolveService(service, object : NsdManager.ResolveListener {
                override fun onServiceResolved(info: NsdServiceInfo) {
                    @Suppress("DEPRECATION")
                    info.host?.hostAddress?.let { onFound(info.serviceName, it) }
                }
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}
            })
        }
        override fun onServiceLost(service: NsdServiceInfo) {}
        override fun onDiscoveryStarted(serviceType: String) {}
        override fun onDiscoveryStopped(serviceType: String) {}
        override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {}
        override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
    }

    fun start() {
        if (running) return
        running = true
        nsd.discoverServices("_droiddock._tcp", NsdManager.PROTOCOL_DNS_SD, listener)
    }

    fun stop() {
        if (!running) return
        running = false
        nsd.stopServiceDiscovery(listener)
    }
}
