package com.kromatv.kroma_tv

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.mediarouter.media.MediaRouteSelector
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaLoadRequestData
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaStatus
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.media.RemoteMediaClient
import com.google.android.gms.common.images.WebImage
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

/**
 * Native Android Google Cast manager using CastContext + MediaRouter.
 * Degrades gracefully to unavailable on devices without Google Play Services (e.g. Fire TV).
 */
class CastManager(
    private val context: Context,
    private val onStateChanged: (Map<String, Any?>) -> Unit,
) {
    companion object {
        private const val TAG = "KromaCastManager"
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val workerExecutor = Executors.newSingleThreadExecutor()
    private var castContext: CastContext? = null
    private var mediaRouter: MediaRouter? = null
    private var routeSelector: MediaRouteSelector? = null
    private var currentSession: CastSession? = null
    private var isDiscovering = false
    private var isConnecting = false
    private var lastTitle: String? = null
    private var lastSubtitle: String? = null
    private var localProxy: LocalStreamProxy? = null
    private val loadGeneration = AtomicInteger(0)
    @Volatile private var disposed = false
    private var lastNotifiedState: Map<String, Any?>? = null
    private val debouncedNotifyRunnable = Runnable {
        emitStateIfChanged()
    }

    private val remoteMediaCallback = object : RemoteMediaClient.Callback() {
        override fun onStatusUpdated() = notifyState()
        override fun onMetadataUpdated() = notifyState()
    }

    private val routeCallback = object : MediaRouter.Callback() {
        override fun onRouteAdded(router: MediaRouter, route: MediaRouter.RouteInfo) = notifyStateDebounced()
        override fun onRouteRemoved(router: MediaRouter, route: MediaRouter.RouteInfo) = notifyStateDebounced()
        override fun onRouteChanged(router: MediaRouter, route: MediaRouter.RouteInfo) = notifyStateDebounced()
        override fun onRouteSelected(router: MediaRouter, route: MediaRouter.RouteInfo, reason: Int) = notifyState()
        override fun onRouteUnselected(router: MediaRouter, route: MediaRouter.RouteInfo, reason: Int) = notifyState()
    }

    private val sessionListener = object : SessionManagerListener<CastSession> {
        override fun onSessionStarting(session: CastSession) {
            isConnecting = true
            notifyState()
        }

        override fun onSessionStarted(session: CastSession, sessionId: String) {
            isConnecting = false
            attachSession(session)
            notifyState()
        }

        override fun onSessionStartFailed(session: CastSession, error: Int) {
            isConnecting = false
            detachSession()
            notifyState()
        }

        override fun onSessionEnding(session: CastSession) {
            notifyState()
        }

        override fun onSessionEnded(session: CastSession, error: Int) {
            isConnecting = false
            detachSession()
            stopProxy()
            notifyState()
        }

        override fun onSessionResuming(session: CastSession, sessionId: String) {
            isConnecting = true
            notifyState()
        }

        override fun onSessionResumed(session: CastSession, wasSuspended: Boolean) {
            isConnecting = false
            attachSession(session)
            notifyState()
        }

        override fun onSessionResumeFailed(session: CastSession, error: Int) {
            isConnecting = false
            detachSession()
            notifyState()
        }

        override fun onSessionSuspended(session: CastSession, reason: Int) {
            notifyState()
        }
    }

    init {
        try {
            val ctx = CastContext.getSharedInstance(context)
            castContext = ctx
            mediaRouter = MediaRouter.getInstance(context)
            routeSelector = MediaRouteSelector.Builder()
                .addControlCategory(
                    CastMediaControlIntent.categoryForCast(
                        CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID,
                    ),
                )
                .build()
            ctx.sessionManager.addSessionManagerListener(sessionListener, CastSession::class.java)
            ctx.sessionManager.currentCastSession?.let { attachSession(it) }
        } catch (t: Throwable) {
            Log.w(TAG, "Google Cast unavailable on this device: ${t.message}")
            castContext = null
        }
    }

    private fun attachSession(session: CastSession) {
        currentSession?.remoteMediaClient?.unregisterCallback(remoteMediaCallback)
        currentSession = session
        session.remoteMediaClient?.registerCallback(remoteMediaCallback)
    }

    private fun detachSession() {
        currentSession?.remoteMediaClient?.unregisterCallback(remoteMediaCallback)
        currentSession = null
        lastTitle = null
        lastSubtitle = null
    }

    fun startDiscovery() {
        val router = mediaRouter ?: return
        val selector = routeSelector ?: return
        mainHandler.post {
            if (!isDiscovering) {
                isDiscovering = true
                router.addCallback(
                    selector,
                    routeCallback,
                    MediaRouter.CALLBACK_FLAG_REQUEST_DISCOVERY or
                        MediaRouter.CALLBACK_FLAG_PERFORM_ACTIVE_SCAN,
                )
            }
            notifyState()
        }
    }

    fun stopDiscovery() {
        val router = mediaRouter ?: return
        mainHandler.post {
            if (isDiscovering) {
                isDiscovering = false
                router.removeCallback(routeCallback)
            }
        }
    }

    fun connectToDevice(routeId: String): Boolean {
        val router = mediaRouter ?: return false
        val route = router.routes.firstOrNull { it.id == routeId } ?: return false
        mainHandler.post {
            isConnecting = true
            notifyState()
            router.selectRoute(route)
        }
        return true
    }

    fun disconnect() {
        mainHandler.post {
            stopProxy()
            castContext?.sessionManager?.endCurrentSession(true)
            mediaRouter?.let { router ->
                router.selectRoute(router.defaultRoute)
            }
            isConnecting = false
            detachSession()
            notifyState()
        }
    }

    fun loadMediaAsync(
        url: String,
        title: String,
        subtitle: String?,
        imageUrl: String?,
        isLive: Boolean,
        startPositionSec: Int,
        userAgent: String?,
        referrer: String?,
        useLocalProxy: Boolean,
        onComplete: (Boolean) -> Unit,
    ) {
        val generation = loadGeneration.incrementAndGet()
        val session = currentSession ?: castContext?.sessionManager?.currentCastSession
        val client = session?.remoteMediaClient
        if (session == null || client == null) {
            mainHandler.post { onComplete(false) }
            return
        }

        stopProxy()
        if (!useLocalProxy) {
            dispatchLoadMedia(
                client = client,
                originalUrl = url,
                targetUrl = url,
                title = title,
                subtitle = subtitle,
                imageUrl = imageUrl,
                isLive = isLive,
                startPositionSec = startPositionSec,
            )
            onComplete(true)
            return
        }

        workerExecutor.execute {
            var targetUrl = url
            var startedProxy: LocalStreamProxy? = null
            val lanIp = resolveWifiIpv4()
            if (lanIp != null) {
                val proxy = LocalStreamProxy(
                    upstreamUrl = url,
                    userAgent = userAgent,
                    referrer = referrer,
                )
                if (proxy.start()) {
                    startedProxy = proxy
                    val ext = if (url.contains(".m3u8", ignoreCase = true)) {
                        "stream.m3u8"
                    } else if (url.contains(".mp4", ignoreCase = true)) {
                        "video.mp4"
                    } else {
                        "stream.ts"
                    }
                    targetUrl = "http://$lanIp:${proxy.port}/$ext"
                }
            }
            mainHandler.post {
                if (disposed || generation != loadGeneration.get()) {
                    startedProxy?.stop()
                    onComplete(false)
                    return@post
                }
                val activeSession = currentSession ?: castContext?.sessionManager?.currentCastSession
                val activeClient = activeSession?.remoteMediaClient
                if (activeClient == null) {
                    startedProxy?.stop()
                    onComplete(false)
                    return@post
                }
                localProxy = startedProxy
                dispatchLoadMedia(
                    client = activeClient,
                    originalUrl = url,
                    targetUrl = targetUrl,
                    title = title,
                    subtitle = subtitle,
                    imageUrl = imageUrl,
                    isLive = isLive,
                    startPositionSec = startPositionSec,
                )
                onComplete(true)
            }
        }
    }

    private fun dispatchLoadMedia(
        client: RemoteMediaClient,
        originalUrl: String,
        targetUrl: String,
        title: String,
        subtitle: String?,
        imageUrl: String?,
        isLive: Boolean,
        startPositionSec: Int,
    ) {
        val contentType = guessMimeType(originalUrl, isLive)
        val metadata = MediaMetadata(
            if (isLive) MediaMetadata.MEDIA_TYPE_TV_SHOW else MediaMetadata.MEDIA_TYPE_MOVIE,
        ).apply {
            putString(MediaMetadata.KEY_TITLE, title)
            if (!subtitle.isNullOrBlank()) {
                putString(MediaMetadata.KEY_SUBTITLE, subtitle)
            }
            if (!imageUrl.isNullOrBlank()) {
                try {
                    addImage(WebImage(Uri.parse(imageUrl)))
                } catch (_: Throwable) {}
            }
        }

        val mediaInfo = MediaInfo.Builder(targetUrl)
            .setStreamType(
                if (isLive) MediaInfo.STREAM_TYPE_LIVE else MediaInfo.STREAM_TYPE_BUFFERED,
            )
            .setContentType(contentType)
            .setMetadata(metadata)
            .build()

        val request = MediaLoadRequestData.Builder()
            .setMediaInfo(mediaInfo)
            .setAutoplay(true)
            .setCurrentTime(if (!isLive && startPositionSec > 0) startPositionSec * 1000L else 0L)
            .build()

        lastTitle = title
        lastSubtitle = subtitle
        client.load(request)
        notifyState()
    }

    fun playOrPause() {
        val client = currentSession?.remoteMediaClient ?: return
        mainHandler.post {
            if (client.isPlaying) client.pause() else client.play()
        }
    }

    fun seekTo(positionSec: Int) {
        val client = currentSession?.remoteMediaClient ?: return
        mainHandler.post {
            @Suppress("DEPRECATION")
            client.seek(positionSec.coerceAtLeast(0) * 1000L)
        }
    }

    fun setVolume(volume: Double) {
        val session = currentSession ?: return
        mainHandler.post {
            try {
                session.volume = volume.coerceIn(0.0, 1.0)
                notifyState()
            } catch (_: Throwable) {}
        }
    }

    fun getState(): Map<String, Any?> {
        val router = mediaRouter
        val selector = routeSelector
        val devices = mutableListOf<Map<String, Any?>>()
        if (router != null && selector != null) {
            for (route in router.routes) {
                if (!route.isDefault && route.matchesSelector(selector)) {
                    devices.add(
                        mapOf(
                            "id" to route.id,
                            "name" to route.name,
                            "description" to (route.description ?: ""),
                            "isSelected" to route.isSelected,
                        ),
                    )
                }
            }
        }

        val session = currentSession
        val client = session?.remoteMediaClient
        val mediaStatus = client?.mediaStatus
        val isPlaying = mediaStatus?.playerState == MediaStatus.PLAYER_STATE_PLAYING
        val isBuffering = mediaStatus?.playerState == MediaStatus.PLAYER_STATE_BUFFERING
        val posSec = ((client?.approximateStreamPosition ?: 0L) / 1000L).toInt().coerceAtLeast(0)
        val durSec = ((client?.streamDuration ?: 0L) / 1000L).toInt().coerceAtLeast(0)

        return mapOf(
            "available" to (castContext != null),
            "isDiscovering" to isDiscovering,
            "isConnecting" to isConnecting,
            "isConnected" to (session != null && session.isConnected),
            "connectedDeviceName" to session?.castDevice?.friendlyName,
            "isPlaying" to isPlaying,
            "isBuffering" to isBuffering,
            "positionSec" to posSec,
            "durationSec" to durSec,
            "volume" to (session?.volume ?: 0.7),
            "title" to lastTitle,
            "subtitle" to lastSubtitle,
            "devices" to devices,
        )
    }

    fun dispose() {
        disposed = true
        loadGeneration.incrementAndGet()
        mainHandler.removeCallbacks(debouncedNotifyRunnable)
        stopDiscovery()
        stopProxy()
        workerExecutor.shutdownNow()
        castContext?.sessionManager?.removeSessionManagerListener(
            sessionListener,
            CastSession::class.java,
        )
        detachSession()
    }

    private fun stopProxy() {
        localProxy?.stop()
        localProxy = null
    }

    private fun notifyStateDebounced() {
        mainHandler.removeCallbacks(debouncedNotifyRunnable)
        mainHandler.postDelayed(debouncedNotifyRunnable, 120L)
    }

    private fun notifyState() {
        mainHandler.removeCallbacks(debouncedNotifyRunnable)
        mainHandler.post(debouncedNotifyRunnable)
    }

    private fun emitStateIfChanged() {
        val next = getState()
        if (next == lastNotifiedState) return
        lastNotifiedState = next
        onStateChanged(next)
    }

    private fun guessMimeType(url: String, isLive: Boolean): String {
        val lower = url.lowercase()
        return when {
            lower.contains(".m3u8") -> "application/x-mpegurl"
            lower.contains(".mpd") -> "application/dash+xml"
            lower.contains(".mp4") -> "video/mp4"
            lower.contains(".mkv") -> "video/x-matroska"
            lower.contains(".webm") -> "video/webm"
            lower.contains(".ts") -> "video/mp2t"
            isLive -> "application/x-mpegurl"
            else -> "video/mp4"
        }
    }

    private fun resolveWifiIpv4(): String? {
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            for (iface in interfaces) {
                if (!iface.isUp || iface.isLoopback) continue
                val addrs = iface.inetAddresses
                for (addr in addrs) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress && addr.isSiteLocalAddress) {
                        return addr.hostAddress
                    }
                }
            }
            null
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * Lightweight local HTTP relay that forwards Chromecast requests to the IPTV
     * upstream server with custom User-Agent / Referer headers and CORS headers.
     */
    private class LocalStreamProxy(
        private val upstreamUrl: String,
        private val userAgent: String?,
        private val referrer: String?,
    ) {
        @Volatile
        private var running = false
        private var serverSocket: ServerSocket? = null
        private val executor = Executors.newFixedThreadPool(4)
        var port: Int = 0
            private set

        fun start(): Boolean {
            return try {
                val sock = ServerSocket(0)
                serverSocket = sock
                port = sock.localPort
                running = true
                executor.execute {
                    while (running) {
                        try {
                            val client = sock.accept()
                            executor.execute { handleClient(client) }
                        } catch (_: Throwable) {
                            break
                        }
                    }
                }
                true
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to start Cast local proxy: ${t.message}")
                false
            }
        }

        fun stop() {
            running = false
            try {
                serverSocket?.close()
            } catch (_: Throwable) {}
            executor.shutdownNow()
        }

        private fun handleClient(client: java.net.Socket) {
            client.use { socket ->
                try {
                    val reader = BufferedReader(InputStreamReader(socket.getInputStream()))
                    val requestLine = reader.readLine() ?: return
                    var rangeHeader: String? = null
                    while (true) {
                        val line = reader.readLine() ?: break
                        if (line.isEmpty()) break
                        if (line.startsWith("Range:", ignoreCase = true)) {
                            rangeHeader = line.substringAfter(":").trim()
                        }
                    }
                    if (!requestLine.startsWith("GET") && !requestLine.startsWith("HEAD")) return

                    val conn = (URL(upstreamUrl).openConnection() as HttpURLConnection).apply {
                        instanceFollowRedirects = true
                        connectTimeout = 10000
                        readTimeout = 15000
                        if (!userAgent.isNullOrBlank()) setRequestProperty("User-Agent", userAgent)
                        if (!referrer.isNullOrBlank()) setRequestProperty("Referer", referrer)
                        if (!rangeHeader.isNullOrBlank()) setRequestProperty("Range", rangeHeader)
                    }

                    val code = conn.responseCode
                    val contentType = conn.contentType ?: "application/octet-stream"
                    val contentLength = conn.contentLengthLong
                    val contentRange = conn.getHeaderField("Content-Range")

                    val out = socket.getOutputStream()
                    val header = StringBuilder()
                    header.append("HTTP/1.1 $code OK\r\n")
                    header.append("Content-Type: $contentType\r\n")
                    header.append("Access-Control-Allow-Origin: *\r\n")
                    header.append("Accept-Ranges: bytes\r\n")
                    if (contentLength >= 0) header.append("Content-Length: $contentLength\r\n")
                    if (!contentRange.isNullOrBlank()) header.append("Content-Range: $contentRange\r\n")
                    header.append("Connection: close\r\n\r\n")
                    out.write(header.toString().toByteArray(Charsets.UTF_8))
                    out.flush()

                    if (requestLine.startsWith("GET")) {
                        conn.inputStream.use { input ->
                            val buf = ByteArray(16 * 1024)
                            while (running) {
                                val read = input.read(buf)
                                if (read <= 0) break
                                out.write(buf, 0, read)
                            }
                            out.flush()
                        }
                    }
                    conn.disconnect()
                } catch (_: Throwable) {
                    // Client disconnected or stream ended
                }
            }
        }
    }
}
