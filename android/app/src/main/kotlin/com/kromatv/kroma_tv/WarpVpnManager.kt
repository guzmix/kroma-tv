package com.kromatv.kroma_tv

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import com.wireguard.crypto.KeyPair
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors

/**
 * Built-in WireGuard / Cloudflare WARP VPN engine for Android TV & Fire TV.
 *
 * Uses the official WireGuard userspace [GoBackend] so the user can toggle
 * Cloudflare WARP directly inside KromaTV with 1 click (and optionally auto-connect
 * on startup) without installing or wrestling with the mobile 1.1.1.1 app on Fire TV.
 */
class WarpVpnManager(private val appContext: Context) {
    companion object {
        const val VPN_PERMISSION_REQUEST_CODE = 7401
        private const val PREFS_NAME = "kroma_warp_vpn_v1"
        private const val KEY_PRIV = "warp_private_key"
        private const val KEY_PUB = "warp_public_key"
        private const val KEY_ADDR_V4 = "warp_addr_v4"
        private const val KEY_PEER_PUB = "warp_peer_pub"
        private const val KEY_ENDPOINT = "warp_endpoint"
        private const val DEFAULT_WARP_PEER_PUB = "bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="
        private const val DEFAULT_WARP_ENDPOINT = "162.159.192.1:2408"
        private const val CLOUDFLARE_WARP_PKG = "com.cloudflare.onedotonedotonedotone"
        private val REG_ENDPOINTS = listOf(
            "https://api.cloudflareclient.com/v0a2158/reg",
            "https://api.cloudflareclient.com/v0a4005/reg",
            "https://api.cloudflareclient.com/v0a1922/reg"
        )
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val prefs by lazy {
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }
    private val backend by lazy { GoBackend(appContext) }

    @Volatile
    private var tunnelState: Tunnel.State = Tunnel.State.DOWN

    @Volatile
    private var isConnecting: Boolean = false

    @Volatile
    private var activeMode: String = "none"

    @Volatile
    private var activeEndpoint: String? = null

    @Volatile
    private var lastSplitAppOnly: Boolean = true

    private val tunnel = object : Tunnel {
        override fun getName(): String = "kroma_warp"
        override fun onStateChange(newState: Tunnel.State) {
            tunnelState = newState
            if (newState == Tunnel.State.DOWN) {
                activeMode = "none"
            }
        }
    }

    fun getStatusMap(): Map<String, Any?> {
        val ownRunning = try {
            backend.getRunningTunnelNames().contains(tunnel.name) ||
                tunnelState == Tunnel.State.UP
        } catch (_: Throwable) {
            tunnelState == Tunnel.State.UP
        }

        val externalVpn = !ownRunning && hasActiveSystemVpn()
        val stateStr = when {
            isConnecting -> "connecting"
            ownRunning || externalVpn -> "connected"
            else -> "disconnected"
        }
        val modeStr = when {
            ownRunning -> if (activeMode == "custom_wg") "custom_wg" else "builtin_warp"
            externalVpn -> "external_vpn"
            else -> "none"
        }
        val detail = when (modeStr) {
            "builtin_warp" -> if (lastSplitAppOnly) {
                "Cloudflare WARP integrado (Solo KromaTV)"
            } else {
                "Cloudflare WARP integrado (Todo el dispositivo)"
            }
            "custom_wg" -> "Túnel WireGuard personalizado"
            "external_vpn" -> "VPN del sistema activa"
            else -> if (isConnecting) "Conectando túnel WARP..." else "Desconectada"
        }

        return mapOf(
            "state" to stateStr,
            "mode" to modeStr,
            "endpoint" to (activeEndpoint ?: prefs.getString(KEY_ENDPOINT, null)),
            "splitTunnelAppOnly" to lastSplitAppOnly,
            "detail" to detail
        )
    }

    fun getStatusAsync(onComplete: (Map<String, Any?>) -> Unit) {
        executor.execute {
            val status = getStatusMap()
            mainHandler.post { onComplete(status) }
        }
    }

    fun dispose() {
        executor.shutdownNow()
    }

    fun preparePermissionIntent(activity: Activity): Intent? {
        return try {
            VpnService.prepare(activity)
        } catch (_: Throwable) {
            null
        }
    }

    fun connect(
        splitTunnelAppOnly: Boolean,
        customWgConfig: String?,
        onComplete: (Result<Map<String, Any?>>) -> Unit
    ) {
        isConnecting = true
        lastSplitAppOnly = splitTunnelAppOnly
        executor.execute {
            try {
                val wgText: String
                val mode: String
                val endpointForStatus: String?

                if (!customWgConfig.isNullOrBlank()) {
                    wgText = applySplitTunnelIfNeeded(customWgConfig, splitTunnelAppOnly)
                    mode = "custom_wg"
                    endpointForStatus = extractEndpointFromWgConf(wgText)
                } else {
                    val profile = getOrRegisterWarpProfile()
                    wgText = buildWarpWgQuickConfig(profile, splitTunnelAppOnly)
                    mode = "builtin_warp"
                    endpointForStatus = profile.endpoint
                }

                val parsed = Config.parse(ByteArrayInputStream(wgText.toByteArray(Charsets.UTF_8)))
                backend.setState(tunnel, Tunnel.State.UP, parsed)
                tunnelState = Tunnel.State.UP
                activeMode = mode
                activeEndpoint = endpointForStatus
                isConnecting = false
                val status = getStatusMap()
                mainHandler.post { onComplete(Result.success(status)) }
            } catch (t: Throwable) {
                isConnecting = false
                tunnelState = Tunnel.State.DOWN
                activeMode = "none"
                mainHandler.post { onComplete(Result.failure(t)) }
            }
        }
    }

    fun disconnect(onComplete: (Result<Map<String, Any?>>) -> Unit) {
        isConnecting = false
        executor.execute {
            try {
                backend.setState(tunnel, Tunnel.State.DOWN, null)
                tunnelState = Tunnel.State.DOWN
                activeMode = "none"
                val status = getStatusMap()
                mainHandler.post { onComplete(Result.success(status)) }
            } catch (t: Throwable) {
                tunnelState = Tunnel.State.DOWN
                activeMode = "none"
                mainHandler.post { onComplete(Result.failure(t)) }
            }
        }
    }

    fun resetRegistration() {
        prefs.edit().clear().apply()
        activeEndpoint = null
    }

    fun openExternalWarpOrSettings(activity: Activity): Boolean {
        val pm = activity.packageManager
        val launchIntent = pm.getLaunchIntentForPackage(CLOUDFLARE_WARP_PKG)
        if (launchIntent != null) {
            launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(launchIntent)
            return true
        }
        return try {
            val vpnIntent = Intent(Settings.ACTION_VPN_SETTINGS).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            activity.startActivity(vpnIntent)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun hasActiveSystemVpn(): Boolean {
        return try {
            val cm = appContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val active = cm.activeNetwork
                val caps = if (active != null) cm.getNetworkCapabilities(active) else null
                if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) {
                    return true
                }
                @Suppress("DEPRECATION")
                cm.allNetworks.any { net ->
                    cm.getNetworkCapabilities(net)
                        ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
                }
            } else {
                false
            }
        } catch (_: Throwable) {
            false
        }
    }

    private data class WarpProfile(
        val privateKey: String,
        val addressV4: String,
        val peerPublicKey: String,
        val endpoint: String
    )

    private fun getOrRegisterWarpProfile(): WarpProfile {
        val savedPriv = prefs.getString(KEY_PRIV, null)
        val savedAddr = prefs.getString(KEY_ADDR_V4, null)
        val savedPeer = prefs.getString(KEY_PEER_PUB, null)
        val savedEndpoint = prefs.getString(KEY_ENDPOINT, null)
        if (!savedPriv.isNullOrBlank() &&
            !savedAddr.isNullOrBlank() &&
            !savedPeer.isNullOrBlank() &&
            !savedEndpoint.isNullOrBlank()
        ) {
            return WarpProfile(savedPriv, savedAddr, savedPeer, savedEndpoint)
        }

        val keyPair = KeyPair()
        val privB64 = keyPair.privateKey.toBase64()
        val pubB64 = keyPair.publicKey.toBase64()

        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        val payload = JSONObject().apply {
            put("key", pubB64)
            put("install_id", "")
            put("fcm_token", "")
            put("tos", sdf.format(Date()))
            put("model", "Android")
            put("type", "Android")
            put("locale", "es_ES")
        }.toString()

        var lastError: Exception? = null
        for (urlStr in REG_ENDPOINTS) {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 9000
                    readTimeout = 9000
                    doOutput = true
                    setRequestProperty("User-Agent", "okhttp/3.12.1")
                    setRequestProperty("CF-Client-Version", "a-6.11-2223")
                    setRequestProperty("Content-Type", "application/json; charset=UTF-8")
                }
                conn.outputStream.use { it.write(payload.toByteArray(Charsets.UTF_8)) }

                val code = conn.responseCode
                val body = (if (code in 200..299) conn.inputStream else conn.errorStream)
                    ?.bufferedReader(Charsets.UTF_8)
                    ?.use { it.readText() }
                    .orEmpty()

                if (code !in 200..299 || body.isBlank()) {
                    lastError = IllegalStateException("Cloudflare WARP HTTP $code")
                    continue
                }

                val root = JSONObject(body)
                val cfg = root.optJSONObject("config")
                val iface = cfg?.optJSONObject("interface")
                val addrs = iface?.optJSONObject("addresses")
                val v4 = addrs?.optString("v4")?.trim().takeIf { !it.isNullOrBlank() }
                    ?: "172.16.0.2"

                val peers = cfg?.optJSONArray("peers")
                val peer0 = if (peers != null && peers.length() > 0) peers.optJSONObject(0) else null
                val peerPub = peer0?.optString("public_key")?.trim()
                    .takeIf { !it.isNullOrBlank() } ?: DEFAULT_WARP_PEER_PUB
                val epObj = peer0?.optJSONObject("endpoint")
                val endpoint = resolveWarpEndpoint(
                    v4Endpoint = epObj?.optString("v4"),
                    hostEndpoint = epObj?.optString("host")
                )

                prefs.edit()
                    .putString(KEY_PRIV, privB64)
                    .putString(KEY_PUB, pubB64)
                    .putString(KEY_ADDR_V4, v4)
                    .putString(KEY_PEER_PUB, peerPub)
                    .putString(KEY_ENDPOINT, endpoint)
                    .apply()

                return WarpProfile(privB64, v4, peerPub, endpoint)
            } catch (e: Exception) {
                lastError = e
            } finally {
                conn?.disconnect()
            }
        }
        throw IllegalStateException(
            "No se pudo registrar dispositivo en Cloudflare WARP (${lastError?.message ?: "sin conexión"})"
        )
    }

    private fun resolveWarpEndpoint(v4Endpoint: String?, hostEndpoint: String?): String {
        val portFromHost = hostEndpoint?.substringAfterLast(':', "")
            ?.toIntOrNull()
            ?.takeIf { it in 1..65535 } ?: 2408

        val cleanV4 = v4Endpoint?.trim().orEmpty()
        if (cleanV4.isNotEmpty()) {
            val hostPart = cleanV4.substringBeforeLast(':')
            val portPart = cleanV4.substringAfterLast(':', "").toIntOrNull() ?: 0
            if (hostPart.isNotEmpty() && hostPart.contains('.')) {
                val finalPort = if (portPart in 1..65535) portPart else portFromHost
                return "$hostPart:$finalPort"
            }
        }
        val cleanHost = hostEndpoint?.trim().orEmpty()
        if (cleanHost.isNotEmpty() && cleanHost.contains(':')) {
            return cleanHost
        }
        return DEFAULT_WARP_ENDPOINT
    }

    private fun buildWarpWgQuickConfig(
        profile: WarpProfile,
        splitTunnelAppOnly: Boolean
    ): String {
        val addr = if (profile.addressV4.contains('/')) {
            profile.addressV4
        } else {
            "${profile.addressV4}/32"
        }
        val sb = StringBuilder()
        sb.appendLine("[Interface]")
        sb.appendLine("PrivateKey = ${profile.privateKey}")
        sb.appendLine("Address = $addr")
        sb.appendLine("DNS = 1.1.1.1, 1.0.0.1")
        sb.appendLine("MTU = 1280")
        if (splitTunnelAppOnly) {
            sb.appendLine("IncludedApplications = ${appContext.packageName}")
        }
        sb.appendLine()
        sb.appendLine("[Peer]")
        sb.appendLine("PublicKey = ${profile.peerPublicKey}")
        sb.appendLine("AllowedIPs = 0.0.0.0/0")
        sb.appendLine("Endpoint = ${profile.endpoint}")
        sb.appendLine("PersistentKeepalive = 25")
        return sb.toString()
    }

    private fun applySplitTunnelIfNeeded(raw: String, splitTunnelAppOnly: Boolean): String {
        val normalized = raw.replace("\r\n", "\n").trim()
        if (!splitTunnelAppOnly) return normalized
        val lower = normalized.lowercase(Locale.US)
        if (lower.contains("includedapplications") || lower.contains("excludedapplications")) {
            return normalized
        }
        val lines = normalized.split('\n').toMutableList()
        val ifaceIdx = lines.indexOfFirst { it.trim().equals("[Interface]", ignoreCase = true) }
        if (ifaceIdx >= 0) {
            lines.add(ifaceIdx + 1, "IncludedApplications = ${appContext.packageName}")
            return lines.joinToString("\n")
        }
        return normalized
    }

    private fun extractEndpointFromWgConf(wgText: String): String? {
        for (line in wgText.lineSequence()) {
            val t = line.trim()
            if (t.startsWith("Endpoint", ignoreCase = true) && t.contains('=')) {
                return t.substringAfter('=').trim().takeIf { it.isNotEmpty() }
            }
        }
        return null
    }
}
