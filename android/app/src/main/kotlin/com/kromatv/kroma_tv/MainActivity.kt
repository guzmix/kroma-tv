package com.kromatv.kroma_tv

import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import android.view.KeyEvent
import android.view.View
import android.view.ViewTreeObserver
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.android.FlutterTextureView
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.flutter.embedding.engine.systemchannels.TextInputChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.lang.reflect.Field
import java.lang.reflect.Method
import java.lang.reflect.Modifier

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "KromaMainActivity"
        private const val UPDATER_CHANNEL = "com.kromatv.kroma_tv/updater"
        private const val REMOTE_CHANNEL = "com.kromatv.kroma_tv/remote"
        private const val VPN_CHANNEL = "com.kromatv.kroma_tv/vpn"
        private const val CAST_CHANNEL = "com.kromatv.kroma_tv/cast"
        private const val BACK_LONG_PRESS_MS = 480L
    }

    private var remoteChannel: MethodChannel? = null
    private var castChannel: MethodChannel? = null
    private var castManager: CastManager? = null
    private var vpnManagerInitialized = false
    private val vpnManager by lazy {
        vpnManagerInitialized = true
        WarpVpnManager(applicationContext)
    }
    private val isTvDevice by lazy { isTelevisionDevice() }
    private var pendingVpnResult: MethodChannel.Result? = null
    private var pendingVpnSplitAppOnly: Boolean = true
    private var pendingVpnCustomConfig: String? = null
    private val backHandler = Handler(Looper.getMainLooper())
    private var backKeyDown = false
    private var backLongPressTriggered = false
    private val backLongPressRunnable = Runnable {
        backLongPressTriggered = true
        remoteChannel?.invokeMethod("onBackLongPress", null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Keep Fire TV / Android TV display awake during live TV & VOD playback
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    override fun setContentView(view: View?) {
        // Google TV / low-RAM Android TV builds enable config_preventImeStartupUnlessTextEditor.
        // Flutter <= 3.50.x does not override FlutterView.onCheckIsTextEditor(), so IMMS rejects
        // startInput with NO_EDITOR and leaves Gboard TV visible without a bound session (D-pad
        // cannot navigate or type). Swap in TvFlutterView on TV devices only until Flutter #193074.
        if (isTvDevice &&
            view is FlutterView &&
            view !is TvFlutterView &&
            !flutterViewOverridesOnCheckIsTextEditor()
        ) {
            val replacement = replaceWithTvFlutterView(view)
            if (replacement != null) {
                super.setContentView(replacement)
                return
            }
        }
        super.setContentView(view)
    }

    private fun flutterViewOverridesOnCheckIsTextEditor(): Boolean {
        return try {
            val method = FlutterView::class.java.getMethod("onCheckIsTextEditor")
            method.declaringClass != View::class.java
        } catch (_: Throwable) {
            false
        }
    }

    private fun replaceWithTvFlutterView(originalView: FlutterView): FlutterView? {
        val engine = flutterEngine ?: return null
        return try {
            val delegateObj = findDelegateObject(this) ?: return null
            val delegateClass = delegateObj.javaClass

            val flutterViewField = findField(
                delegateClass,
                FlutterView::class.java,
                "flutterView",
            ) ?: return null
            val uiListenerField = findField(
                delegateClass,
                FlutterUiDisplayListener::class.java,
                "flutterUiDisplayListener",
            ) ?: return null
            val preDrawField = findField(
                delegateClass,
                ViewTreeObserver.OnPreDrawListener::class.java,
                "activePreDrawListener",
            ) ?: return null
            val delayMethod = findDelayFirstAndroidViewDraw(delegateClass) ?: return null

            val uiListener = uiListenerField.get(delegateObj) as? FlutterUiDisplayListener
                ?: return null
            val existingPreDraw = preDrawField.get(delegateObj) as? ViewTreeObserver.OnPreDrawListener

            if (existingPreDraw != null) {
                originalView.viewTreeObserver.removeOnPreDrawListener(existingPreDraw)
                preDrawField.set(delegateObj, null)
            }
            originalView.removeOnFirstFrameRenderedListener(uiListener)
            originalView.detachFromFlutterEngine()

            val tvFlutterView = if (renderMode == RenderMode.surface) {
                val surfaceView = FlutterSurfaceView(
                    this,
                    transparencyMode == TransparencyMode.transparent,
                )
                onFlutterSurfaceViewCreated(surfaceView)
                TvFlutterView(this, surfaceView)
            } else {
                val textureView = FlutterTextureView(this)
                textureView.setOpaque(transparencyMode == TransparencyMode.opaque)
                onFlutterTextureViewCreated(textureView)
                TvFlutterView(this, textureView)
            }

            tvFlutterView.id = originalView.id
            tvFlutterView.addOnFirstFrameRenderedListener(uiListener)
            if (attachToEngineAutomatically()) {
                tvFlutterView.attachToFlutterEngine(engine)
            }
            flutterViewField.set(delegateObj, tvFlutterView)

            if (renderMode == RenderMode.surface && existingPreDraw != null) {
                delayMethod.invoke(delegateObj, tvFlutterView)
            }
            tvFlutterView
        } catch (t: Throwable) {
            Log.w(TAG, "Falling back to default FlutterView", t)
            null
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == WarpVpnManager.VPN_PERMISSION_REQUEST_CODE) {
            val callback = pendingVpnResult
            pendingVpnResult = null
            if (callback != null) {
                if (resultCode == android.app.Activity.RESULT_OK) {
                    vpnManager.connect(
                        splitTunnelAppOnly = pendingVpnSplitAppOnly,
                        customWgConfig = pendingVpnCustomConfig
                    ) { outcome ->
                        outcome.fold(
                            onSuccess = { callback.success(it) },
                            onFailure = { callback.error("VPN_CONNECT_ERROR", it.message, null) }
                        )
                    }
                } else {
                    callback.error(
                        "VPN_PERMISSION_DENIED",
                        "Permiso de VPN cancelado por el usuario",
                        null
                    )
                }
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        castManager?.dispose()
        castManager = null
        if (vpnManagerInitialized) {
            vpnManager.dispose()
        }
        super.onDestroy()
    }

    override fun onPause() {
        cancelBackHold()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        if (!hasFocus) cancelBackHold()
        super.onWindowFocusChanged(hasFocus)
    }

    private fun cancelBackHold() {
        backHandler.removeCallbacks(backLongPressRunnable)
        backKeyDown = false
        backLongPressTriggered = false
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.keyCode == KeyEvent.KEYCODE_BACK) {
            when (event.action) {
                KeyEvent.ACTION_DOWN -> {
                    if (event.repeatCount == 0 && !backKeyDown) {
                        backKeyDown = true
                        backLongPressTriggered = false
                        backHandler.removeCallbacks(backLongPressRunnable)
                        backHandler.postDelayed(backLongPressRunnable, BACK_LONG_PRESS_MS)
                    }
                    return true
                }

                KeyEvent.ACTION_UP -> {
                    backHandler.removeCallbacks(backLongPressRunnable)
                    val wasLongPress = backLongPressTriggered
                    backKeyDown = false
                    backLongPressTriggered = false
                    if (wasLongPress) {
                        return true
                    }
                    if (!event.isCanceled) {
                        @Suppress("DEPRECATION")
                        onBackPressed()
                    }
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun isTelevisionDevice(): Boolean {
        val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        if (uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION) {
            return true
        }
        if (packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) {
            return true
        }
        if (packageManager.hasSystemFeature("amazon.hardware.fire_tv")) {
            return true
        }
        return false
    }

    private fun getOrCreateCastManager(cChannel: MethodChannel): CastManager? {
        if (isTvDevice) return null
        castManager?.let { return it }
        return CastManager(this) { stateMap ->
            cChannel.invokeMethod("onCastStateChanged", stateMap)
        }.also { castManager = it }
    }

    private fun unavailableCastState(): Map<String, Any?> = mapOf(
        "available" to false,
        "isDiscovering" to false,
        "isConnecting" to false,
        "isConnected" to false,
        "connectedDeviceName" to null,
        "isPlaying" to false,
        "isBuffering" to false,
        "positionSec" to 0,
        "durationSec" to 0,
        "volume" to 0.7,
        "title" to null,
        "subtitle" to null,
        "devices" to emptyList<Map<String, Any?>>(),
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        remoteChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            REMOTE_CHANNEL
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTvDevice" -> result.success(isTvDevice)
                    else -> result.notImplemented()
                }
            }
        }

        val cChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CAST_CHANNEL
        )
        castChannel = cChannel
        cChannel.setMethodCallHandler { call, result ->
            val manager = getOrCreateCastManager(cChannel)
            if (manager == null) {
                when (call.method) {
                    "getState" -> result.success(unavailableCastState())
                    "connect", "loadMedia" -> result.success(false)
                    "startDiscovery", "stopDiscovery", "disconnect",
                    "playOrPause", "seekTo", "setVolume" -> result.success(true)
                    else -> result.notImplemented()
                }
                return@setMethodCallHandler
            }
            when (call.method) {
                "getState" -> result.success(manager.getState())
                "startDiscovery" -> {
                    manager.startDiscovery()
                    result.success(true)
                }
                "stopDiscovery" -> {
                    manager.stopDiscovery()
                    result.success(true)
                }
                "connect" -> {
                    val routeId = call.argument<String>("id") ?: ""
                    result.success(manager.connectToDevice(routeId))
                }
                "disconnect" -> {
                    manager.disconnect()
                    result.success(true)
                }
                "loadMedia" -> {
                    manager.loadMediaAsync(
                        url = call.argument<String>("url") ?: "",
                        title = call.argument<String>("title") ?: "KromaTV",
                        subtitle = call.argument<String>("subtitle"),
                        imageUrl = call.argument<String>("imageUrl"),
                        isLive = call.argument<Boolean>("isLive") ?: false,
                        startPositionSec = call.argument<Int>("startPositionSec") ?: 0,
                        userAgent = call.argument<String>("userAgent"),
                        referrer = call.argument<String>("referrer"),
                        useLocalProxy = call.argument<Boolean>("useLocalProxy") ?: false,
                    ) { ok ->
                        result.success(ok)
                    }
                }
                "playOrPause" -> {
                    manager.playOrPause()
                    result.success(true)
                }
                "seekTo" -> {
                    manager.seekTo(call.argument<Int>("positionSec") ?: 0)
                    result.success(true)
                }
                "setVolume" -> {
                    manager.setVolume(call.argument<Double>("volume") ?: 0.7)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VPN_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> vpnManager.getStatusAsync { status ->
                    result.success(status)
                }

                "connect" -> {
                    val splitAppOnly = call.argument<Boolean>("splitTunnelAppOnly") ?: true
                    val customConfig = call.argument<String>("customConfig")
                    val prepIntent = vpnManager.preparePermissionIntent(this)
                    if (prepIntent != null) {
                        pendingVpnResult?.error("VPN_SUPERSEDED", "Nueva solicitud de conexión", null)
                        pendingVpnResult = result
                        pendingVpnSplitAppOnly = splitAppOnly
                        pendingVpnCustomConfig = customConfig
                        @Suppress("DEPRECATION")
                        startActivityForResult(prepIntent, WarpVpnManager.VPN_PERMISSION_REQUEST_CODE)
                    } else {
                        vpnManager.connect(
                            splitTunnelAppOnly = splitAppOnly,
                            customWgConfig = customConfig
                        ) { outcome ->
                            outcome.fold(
                                onSuccess = { result.success(it) },
                                onFailure = { result.error("VPN_CONNECT_ERROR", it.message, null) }
                            )
                        }
                    }
                }

                "disconnect" -> {
                    vpnManager.disconnect { outcome ->
                        outcome.fold(
                            onSuccess = { result.success(it) },
                            onFailure = { result.error("VPN_DISCONNECT_ERROR", it.message, null) }
                        )
                    }
                }

                "resetRegistration" -> {
                    vpnManager.resetRegistration()
                    result.success(true)
                }

                "openExternalWarpOrSettings" -> {
                    result.success(vpnManager.openExternalWarpOrSettings(this))
                }

                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UPDATER_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDeviceInfo" -> {
                    try {
                        val pkgInfo = packageManager.getPackageInfo(packageName, 0)
                        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pkgInfo.longVersionCode.toInt()
                        } else {
                            @Suppress("DEPRECATION")
                            pkgInfo.versionCode
                        }
                        val canInstall = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls()
                        result.success(
                            mapOf(
                                "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                                "versionCode" to versionCode,
                                "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                                "canInstallPackages" to canInstall
                            )
                        )
                    } catch (e: Exception) {
                        result.error("DEVICE_INFO_ERROR", e.message, null)
                    }
                }

                "canRequestPackageInstalls" -> {
                    val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                        packageManager.canRequestPackageInstalls()
                    result.success(allowed)
                }

                "openInstallPermissionSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val intent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                        }
                        result.success(true)
                    } catch (_: ActivityNotFoundException) {
                        // Fire OS / stripped TV settings fallback
                        try {
                            val fallback = Intent(Settings.ACTION_SECURITY_SETTINGS).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(fallback)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SETTINGS_UNAVAILABLE", e.message, null)
                        }
                    }
                }

                "installApk" -> {
                    val filePath = call.argument<String>("path")
                    if (filePath.isNullOrBlank()) {
                        result.error("INVALID_PATH", "Ruta de APK vacía", null)
                        return@setMethodCallHandler
                    }
                    val apkFile = File(filePath)
                    if (!apkFile.exists()) {
                        result.error("FILE_NOT_FOUND", "No existe el APK: $filePath", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val contentUri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            apkFile
                        )
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(contentUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(installIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERROR", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private class TvFlutterView : FlutterView {
        private var hasFrameworkTextEditor = false
        private var isVirtualDisplayPlatformViewEditor = false

        constructor(context: Context, surfaceView: FlutterSurfaceView) : super(context, surfaceView)
        constructor(context: Context, textureView: FlutterTextureView) : super(context, textureView)

        override fun attachToFlutterEngine(flutterEngine: FlutterEngine) {
            super.attachToFlutterEngine(flutterEngine)
            installTextInputObserver(flutterEngine.textInputChannel)
        }

        override fun detachFromFlutterEngine() {
            hasFrameworkTextEditor = false
            isVirtualDisplayPlatformViewEditor = false
            super.detachFromFlutterEngine()
        }

        override fun onCheckIsTextEditor(): Boolean {
            if (super.onCheckIsTextEditor()) {
                return true
            }
            return isAttachedToFlutterEngine &&
                (hasFrameworkTextEditor || isVirtualDisplayPlatformViewEditor)
        }

        private fun installTextInputObserver(textInputChannel: TextInputChannel) {
            try {
                val handlerField = findField(
                    TextInputChannel::class.java,
                    TextInputChannel.TextInputMethodHandler::class.java,
                    "textInputMethodHandler",
                ) ?: return
                val existing = handlerField.get(textInputChannel)
                    as? TextInputChannel.TextInputMethodHandler
                    ?: return
                if (existing is ObservingTextInputHandler) return
                textInputChannel.setTextInputMethodHandler(
                    ObservingTextInputHandler(existing) { frameworkEditor, virtualDisplayEditor ->
                        hasFrameworkTextEditor = frameworkEditor
                        isVirtualDisplayPlatformViewEditor = virtualDisplayEditor
                    },
                )
            } catch (t: Throwable) {
                Log.w(TAG, "Unable to observe TextInputChannel state", t)
            }
        }

        private class ObservingTextInputHandler(
            private val delegate: TextInputChannel.TextInputMethodHandler,
            private val onEditorStateChanged: (frameworkEditor: Boolean, virtualDisplayEditor: Boolean) -> Unit,
        ) : TextInputChannel.TextInputMethodHandler by delegate {
            private var virtualDisplayEditor = false

            override fun setClient(
                textInputClientId: Int,
                configuration: TextInputChannel.Configuration,
            ) {
                virtualDisplayEditor = false
                val isFrameworkEditor =
                    configuration.inputType.type != TextInputChannel.TextInputType.NONE
                onEditorStateChanged(isFrameworkEditor, false)
                delegate.setClient(textInputClientId, configuration)
            }

            override fun setPlatformViewClient(id: Int, usesVirtualDisplay: Boolean) {
                virtualDisplayEditor = usesVirtualDisplay
                onEditorStateChanged(false, usesVirtualDisplay)
                delegate.setPlatformViewClient(id, usesVirtualDisplay)
            }

            override fun clearClient() {
                if (!virtualDisplayEditor) {
                    onEditorStateChanged(false, false)
                }
                delegate.clearClient()
            }
        }
    }
}

/**
 * Flutter's embedding fields are obfuscated by R8 in release builds, so look
 * them up by type when the original name is unavailable. The reflection is
 * still needed because FlutterActivity privately owns its FlutterView.
 */
private fun findDelegateObject(activity: FlutterActivity): Any? {
    val fields = FlutterActivity::class.java.declaredFields
        .sortedByDescending { it.name == "delegate" }
    for (field in fields) {
        if (Modifier.isStatic(field.modifiers)) continue
        try {
            field.isAccessible = true
            val value = field.get(activity) ?: continue
            val ownsFlutterView = value.javaClass.declaredFields.any {
                FlutterView::class.java.isAssignableFrom(it.type)
            }
            if (ownsFlutterView) return value
        } catch (_: Throwable) {
            // Try the next candidate field.
        }
    }
    return null
}

private fun findField(owner: Class<*>, type: Class<*>, preferredName: String): Field? {
    val byName = try {
        owner.getDeclaredField(preferredName)
    } catch (_: Throwable) {
        null
    }
    val field = byName?.takeIf { type.isAssignableFrom(it.type) }
        ?: owner.declaredFields.firstOrNull { type.isAssignableFrom(it.type) }
        ?: return null
    field.isAccessible = true
    return field
}

private fun findDelayFirstAndroidViewDraw(owner: Class<*>): Method? {
    val byName = try {
        owner.getDeclaredMethod("delayFirstAndroidViewDraw", FlutterView::class.java)
    } catch (_: Throwable) {
        null
    }
    val method = byName ?: owner.declaredMethods.firstOrNull {
        it.parameterTypes.size == 1 &&
            it.parameterTypes[0] == FlutterView::class.java &&
            it.returnType == Void.TYPE
    } ?: return null
    method.isAccessible = true
    return method
}
