package com.kromatv.kroma_tv

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent
import android.view.WindowManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "com.kromatv.kroma_tv/updater"
        private const val REMOTE_CHANNEL = "com.kromatv.kroma_tv/remote"
        private const val VPN_CHANNEL = "com.kromatv.kroma_tv/vpn"
        private const val BACK_LONG_PRESS_MS = 480L
    }

    private var remoteChannel: MethodChannel? = null
    private val vpnManager by lazy { WarpVpnManager(applicationContext) }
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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        remoteChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            REMOTE_CHANNEL
        )

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VPN_CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getStatus" -> result.success(vpnManager.getStatusMap())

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
}
