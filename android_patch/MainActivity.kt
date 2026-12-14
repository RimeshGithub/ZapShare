// KEEP the first line of your existing MainActivity.kt (the `package ...` line) and paste the rest below it.
// package com.your.app   <-- keep YOUR existing line here

import android.Manifest
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pGroup
import android.net.wifi.p2p.WifiP2pInfo
import android.net.wifi.p2p.WifiP2pManager
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.SoftApConfiguration
import android.net.wifi.WifiConfiguration
import java.net.Inet4Address
import android.net.Uri
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null
    private var netCb: ConnectivityManager.NetworkCallback? = null
    private var pendingPerm: ((Boolean) -> Unit)? = null
    private val thumbPool = java.util.concurrent.Executors.newFixedThreadPool(3)

    // Wi-Fi Direct (WifiP2pManager)
    private var p2p: WifiP2pManager? = null
    private var p2pCh: WifiP2pManager.Channel? = null
    private var p2pActive = false
    private var p2pRx: BroadcastReceiver? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "zapshare/device")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasAllFilesAccess" -> result.success(hasAccess())
                "requestAllFilesAccess" -> {
                    requestAccess()
                    result.success(null)
                }
                "listApps" -> thread {
                    val list = try { listApps() } catch (e: Exception) { emptyList<Map<String, Any?>>() }
                    runOnUiThread { result.success(list) }
                }
                "mediaThumb" -> {
                    val path = call.argument<String>("path") ?: ""
                    val video = call.argument<Boolean>("video") ?: true
                    val apk = call.argument<Boolean>("apk") ?: false
                    val size = call.argument<Int>("size") ?: 160
                    thumbPool.execute {
                        val bytes = try { if (apk) apkIcon(path) else mediaThumb(path, video, size) } catch (e: Throwable) { null }
                        runOnUiThread { result.success(bytes) }
                    }
                }
                "startHotspot" -> startHotspot(result)
                "hostIp" -> result.success(hostIp())
                "wifiEnabled" -> result.success(
                    (applicationContext.getSystemService(WIFI_SERVICE) as WifiManager).isWifiEnabled
                )
                "openWifiPanel" -> {
                    // Wi-Fi only: open the Wi-Fi settings page directly. (The Android 10+ "Internet" panel also shows
                    // a mobile network switch, which we deliberately avoid.)
                    try { startActivity(Intent(Settings.ACTION_WIFI_SETTINGS)) } catch (_: Exception) {}
                    result.success(true)
                }
                "p2pCreateGroup" -> p2pCreateGroup(
                    call.argument<String>("ssid") ?: "",
                    call.argument<String>("pass") ?: "",
                    result
                )
                "p2pConnect" -> p2pConnect(
                    call.argument<String>("ssid") ?: "",
                    call.argument<String>("pass") ?: "",
                    call.argument<Int>("timeoutMs") ?: 30000,
                    result
                )
                "p2pRemoveGroup" -> p2pRemoveGroup(result)
                "stopHotspot" -> {
                    stopHotspot()
                    result.success(null)
                }
                "joinNetwork" -> joinNetwork(
                    call.argument<String>("ssid") ?: "",
                    call.argument<String>("pass") ?: "",
                    call.argument<String>("security") ?: "WPA2",
                    call.argument<Int>("timeoutMs") ?: 40000,
                    result
                )
                "leaveNetwork" -> {
                    leaveNetwork()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        p2pRemoveGroup(null)
        stopHotspot()
        leaveNetwork()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 7) {
            val cb = pendingPerm
            pendingPerm = null
            cb?.invoke(grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED })
        }
    }

    // ------------------------------------------------------------ file access

    private fun hasAccess(): Boolean =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) Environment.isExternalStorageManager()
        else checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED

    private fun requestAccess() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName")))
            } catch (e: Exception) {
                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            requestPermissions(arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE), 1)
        }
    }

    // ----------------------------------------------------------- installed apps

    private fun iconPng(d: Drawable): ByteArray {
        val s = 96
        val bmp = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        d.setBounds(0, 0, s, s)
        d.draw(c)
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 90, out)
        return out.toByteArray()
    }

    private fun listApps(): List<Map<String, Any?>> {
        val pm = packageManager
        val res = ArrayList<Map<String, Any?>>()
        for (ai in pm.getInstalledApplications(0)) {
            val isSystem = (ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0 &&
                (ai.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) == 0
            if (isSystem || ai.packageName == packageName) continue
            val apk = File(ai.sourceDir)
            if (!apk.exists()) continue
            res.add(
                mapOf(
                    "name" to pm.getApplicationLabel(ai).toString(),
                    "package" to ai.packageName,
                    "apk" to ai.sourceDir,
                    "size" to apk.length(),
                    "icon" to try { iconPng(pm.getApplicationIcon(ai)) } catch (e: Exception) { null },
                )
            )
        }
        return res
    }

    // ------------------------------------------------- video / music thumbnails

    /** Launcher icon of an .apk file (PNG), read straight from the archive; null if it has none / is not a plain apk. */
    @Suppress("DEPRECATION")
    private fun apkIcon(path: String): ByteArray? {
        if (path.isEmpty() || !File(path).exists()) return null
        val pm = packageManager
        val info = pm.getPackageArchiveInfo(path, 0) ?: return null
        val ai = info.applicationInfo ?: return null
        ai.sourceDir = path
        ai.publicSourceDir = path
        if (ai.icon == 0) return null // no icon of its own: let the app show its default
        return iconPng(ai.loadIcon(pm))
    }

    /** JPEG bytes of a video frame (video=true) or an audio file's embedded cover art (video=false); null if none. */
    private fun mediaThumb(path: String, video: Boolean, size: Int): ByteArray? {
        if (path.isEmpty() || !File(path).exists()) return null
        val mmr = android.media.MediaMetadataRetriever()
        try {
            mmr.setDataSource(path)
            var bmp: Bitmap? = null
            if (video) {
                bmp = mmr.getFrameAtTime(1_000_000L, android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                    ?: mmr.getFrameAtTime(0L)
                    ?: mmr.frameAtTime
            } else {
                val pic = mmr.embeddedPicture ?: return null
                val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                android.graphics.BitmapFactory.decodeByteArray(pic, 0, pic.size, bounds)
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= size && bounds.outHeight / (sample * 2) >= size) sample *= 2
                val opts = android.graphics.BitmapFactory.Options().apply { inSampleSize = sample }
                bmp = android.graphics.BitmapFactory.decodeByteArray(pic, 0, pic.size, opts)
            }
            if (bmp == null) return null
            // centre-crop to a square, then scale down to `size`
            val side = minOf(bmp.width, bmp.height)
            val sq = Bitmap.createBitmap(bmp, (bmp.width - side) / 2, (bmp.height - side) / 2, side, side)
            val out = if (side > size) Bitmap.createScaledBitmap(sq, size, size, true) else sq
            val bos = ByteArrayOutputStream()
            out.compress(Bitmap.CompressFormat.JPEG, 82, bos)
            return bos.toByteArray()
        } finally {
            try { mmr.release() } catch (_: Throwable) {}
        }
    }

    // -------------------------------------------------- hotspot (sender side)

    private fun reply(result: MethodChannel.Result, value: Any?) = runOnUiThread { result.success(value) }

    private fun startHotspot(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            result.success(mapOf("ok" to false, "error" to "unsupported"))
            return
        }
        val needed = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION
        if (checkSelfPermission(needed) != PackageManager.PERMISSION_GRANTED) {
            pendingPerm = { granted ->
                if (granted) startHotspot(result)
                else result.success(mapOf("ok" to false, "error" to "permission_denied"))
            }
            requestPermissions(arrayOf(needed), 7)
            return
        }
        if (Build.VERSION.SDK_INT < 33) {
            val lm = getSystemService(LOCATION_SERVICE) as LocationManager
            if (!lm.isLocationEnabled) {
                result.success(mapOf("ok" to false, "error" to "location_off"))
                return
            }
        }
        stopHotspot()
        val wm = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
        var replied = false
        fun once(v: Map<String, Any?>) {
            if (!replied) {
                replied = true
                reply(result, v)
            }
        }
        try {
            wm.startLocalOnlyHotspot(object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(r: WifiManager.LocalOnlyHotspotReservation) {
                    hotspot = r
                    var ssid = ""
                    var pass = ""
                    var sec = "WPA2"
                    if (Build.VERSION.SDK_INT >= 30) {
                        val c = r.softApConfiguration
                        @Suppress("DEPRECATION")
                        ssid = c.ssid ?: (if (Build.VERSION.SDK_INT >= 33) c.wifiSsid?.toString() else null) ?: ""
                        pass = c.passphrase ?: ""
                        sec = when (c.securityType) {
                            SoftApConfiguration.SECURITY_TYPE_OPEN -> "OPEN"
                            SoftApConfiguration.SECURITY_TYPE_WPA3_SAE -> "WPA3"
                            SoftApConfiguration.SECURITY_TYPE_WPA3_SAE_TRANSITION -> "WPA2"
                            else -> "WPA2"
                        }
                    } else {
                        @Suppress("DEPRECATION")
                        val c = r.wifiConfiguration
                        ssid = c?.SSID ?: ""
                        pass = c?.preSharedKey ?: ""
                    }
                    once(mapOf(
                        "ok" to true,
                        "ssid" to ssid.removeSurrounding("\""),
                        "pass" to pass.removeSurrounding("\""),
                        "security" to sec,
                        "ip" to hostIp(),
                    ))
                }

                override fun onStopped() {
                    hotspot = null
                    runOnUiThread { channel?.invokeMethod("hotspotStopped", null) }
                }

                override fun onFailed(reason: Int) {
                    once(mapOf("ok" to false, "error" to "failed", "reason" to reason))
                }
            }, Handler(Looper.getMainLooper()))
        } catch (e: SecurityException) {
            once(mapOf("ok" to false, "error" to "permission_denied"))
        } catch (e: Exception) {
            once(mapOf("ok" to false, "error" to "failed", "message" to (e.message ?: "")))
        }
    }

    /** Best-effort IPv4 of this device on its own hotspot interface (the address the sender connects to). */
    private fun hostIp(): String? {
        try {
            val ifs = java.net.NetworkInterface.getNetworkInterfaces() ?: return null
            for (i in ifs) {
                if (!i.isUp || i.isLoopback) continue
                val n = i.name.lowercase()
                if (!(n.startsWith("wlan") || n.startsWith("ap") || n.startsWith("swlan"))) continue
                for (a in i.inetAddresses) {
                    if (a is Inet4Address && !a.isLoopbackAddress && a.isSiteLocalAddress) return a.hostAddress
                }
            }
        } catch (_: Exception) {}
        return null
    }

    private fun stopHotspot() {
        try { hotspot?.close() } catch (_: Exception) {}
        hotspot = null
    }


    // ------------------------------------------------------------- Wi-Fi Direct

    private fun p2pReady(): Boolean {
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT)) return false
        if (p2p == null) {
            p2p = getSystemService(Context.WIFI_P2P_SERVICE) as? WifiP2pManager
            p2pCh = p2p?.initialize(this, Looper.getMainLooper(), null)
        }
        return p2p != null && p2pCh != null
    }

    /** Runs [go] once the Nearby devices (API 33+) / Location (API 32-) permission is held; false = denied/off. */
    private fun p2pPermitted(result: MethodChannel.Result, go: () -> Unit) {
        val needed = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION
        if (checkSelfPermission(needed) != PackageManager.PERMISSION_GRANTED) {
            pendingPerm = { granted ->
                if (granted) p2pPermitted(result, go)
                else result.success(mapOf("ok" to false, "error" to "permission_denied"))
            }
            requestPermissions(arrayOf(needed), 7)
            return
        }
        if (Build.VERSION.SDK_INT < 33) {
            val lm = getSystemService(LOCATION_SERVICE) as LocationManager
            if (!lm.isLocationEnabled) {
                result.success(mapOf("ok" to false, "error" to "location_off"))
                return
            }
        }
        go()
    }

    private fun p2pReason(code: Int): String = when (code) {
        WifiP2pManager.P2P_UNSUPPORTED -> "unsupported"
        WifiP2pManager.BUSY -> "busy"
        WifiP2pManager.NO_SERVICE_REQUESTS -> "failed"
        else -> "failed"
    }

    private fun watchP2p() {
        if (p2pRx != null) return
        val rx = object : BroadcastReceiver() {
            override fun onReceive(c: Context?, i: Intent?) {
                if (i?.action != WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION || !p2pActive) return
                val m = p2p ?: return
                val ch = p2pCh ?: return
                m.requestConnectionInfo(ch) { info ->
                    if (p2pActive && info != null && !info.groupFormed) {
                        p2pActive = false
                        channel?.invokeMethod("hotspotStopped", null)
                    }
                }
            }
        }
        p2pRx = rx
        val f = IntentFilter(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(rx, f, Context.RECEIVER_NOT_EXPORTED) else registerReceiver(rx, f)
    }

    private fun unwatchP2p() {
        p2pRx?.let { try { unregisterReceiver(it) } catch (_: Exception) {} }
        p2pRx = null
    }

    /** Receiver: create a Wi-Fi Direct group (this device becomes the group owner) and report its credentials. */
    @SuppressLint("MissingPermission")
    private fun p2pCreateGroup(ssid: String, pass: String, result: MethodChannel.Result) {
        if (!p2pReady()) {
            result.success(mapOf("ok" to false, "error" to "unsupported"))
            return
        }
        p2pPermitted(result) {
            val m = p2p!!
            val ch = p2pCh!!
            var replied = false
            fun once(v: Map<String, Any?>) {
                if (!replied) { replied = true; reply(result, v) }
            }
            fun readGroup(tries: Int) {
                m.requestGroupInfo(ch) { g: WifiP2pGroup? ->
                    val name = g?.networkName
                    if (g != null && !name.isNullOrEmpty()) {
                        m.requestConnectionInfo(ch) { info: WifiP2pInfo? ->
                            p2pActive = true
                            watchP2p()
                            once(mapOf(
                                "ok" to true,
                                "ssid" to name,
                                "pass" to (g.passphrase ?: ""),
                                "security" to "WPA2",
                                "ip" to (info?.groupOwnerAddress?.hostAddress ?: "192.168.49.1"),
                            ))
                        }
                    } else if (tries > 0) {
                        Handler(Looper.getMainLooper()).postDelayed({ readGroup(tries - 1) }, 500)
                    } else once(mapOf("ok" to false, "error" to "failed", "message" to "group info unavailable"))
                }
            }
            fun create() {
                val l = object : WifiP2pManager.ActionListener {
                    override fun onSuccess() = readGroup(10)
                    override fun onFailure(reason: Int) = once(mapOf("ok" to false, "error" to p2pReason(reason), "reason" to reason))
                }
                try {
                    if (Build.VERSION.SDK_INT >= 29 && ssid.startsWith("DIRECT-") && pass.length >= 8) {
                        val cfg = WifiP2pConfig.Builder()
                            .setNetworkName(ssid)
                            .setPassphrase(pass)
                            .enablePersistentMode(false)
                            .setGroupOperatingBand(WifiP2pConfig.GROUP_OWNER_BAND_2GHZ)
                            .build()
                        m.createGroup(ch, cfg, l)
                    } else {
                        m.createGroup(ch, l) // Android 8/9: the system picks name and password; we read them back
                    }
                } catch (e: SecurityException) {
                    once(mapOf("ok" to false, "error" to "permission_denied"))
                } catch (e: Exception) {
                    once(mapOf("ok" to false, "error" to "failed", "message" to (e.message ?: "")))
                }
            }
            // A group left over from an earlier session would make createGroup fail with BUSY: remove it first.
            m.requestGroupInfo(ch) { old ->
                if (old != null) {
                    m.removeGroup(ch, object : WifiP2pManager.ActionListener {
                        override fun onSuccess() { Handler(Looper.getMainLooper()).postDelayed({ create() }, 600) }
                        override fun onFailure(reason: Int) = create()
                    })
                } else create()
            }
        }
    }

    /** Sender: join the receiver's Wi-Fi Direct group by name + passphrase (Android 10+). */
    @SuppressLint("MissingPermission")
    private fun p2pConnect(ssid: String, pass: String, timeoutMs: Int, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 29 || !p2pReady()) {
            result.success(mapOf("ok" to false, "error" to "unsupported"))
            return
        }
        p2pPermitted(result) {
            val m = p2p!!
            val ch = p2pCh!!
            var replied = false
            fun once(v: Map<String, Any?>) {
                if (!replied) { replied = true; reply(result, v) }
            }
            val t0 = System.currentTimeMillis()
            val h = Handler(Looper.getMainLooper())
            fun waitFormed() {
                m.requestConnectionInfo(ch) { info: WifiP2pInfo? ->
                    if (info != null && info.groupFormed && info.groupOwnerAddress != null) {
                        p2pActive = true
                        watchP2p()
                        once(mapOf("ok" to true, "gateway" to info.groupOwnerAddress.hostAddress))
                    } else if (System.currentTimeMillis() - t0 > timeoutMs) {
                        try { m.cancelConnect(ch, null) } catch (_: Exception) {}
                        once(mapOf("ok" to false, "error" to "unavailable"))
                    } else h.postDelayed({ waitFormed() }, 700)
                }
            }
            fun connect() {
                try {
                    val cfg = WifiP2pConfig.Builder()
                        .setNetworkName(ssid)
                        .setPassphrase(pass)
                        .enablePersistentMode(false)
                        .build()
                    m.connect(ch, cfg, object : WifiP2pManager.ActionListener {
                        override fun onSuccess() = waitFormed()
                        override fun onFailure(reason: Int) = once(mapOf("ok" to false, "error" to p2pReason(reason), "reason" to reason))
                    })
                } catch (e: SecurityException) {
                    once(mapOf("ok" to false, "error" to "permission_denied"))
                } catch (e: Exception) {
                    once(mapOf("ok" to false, "error" to "failed", "message" to (e.message ?: "")))
                }
            }
            // Scanning first makes the framework aware of the group owner, which many devices need before connect().
            m.discoverPeers(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() { h.postDelayed({ connect() }, 1500) }
                override fun onFailure(reason: Int) = connect()
            })
        }
    }

    /** Leaves/removes the group (works for both the owner and a client). */
    @SuppressLint("MissingPermission")
    private fun p2pRemoveGroup(result: MethodChannel.Result?) {
        p2pActive = false
        unwatchP2p()
        val m = p2p
        val ch = p2pCh
        if (m == null || ch == null) {
            result?.success(null)
            return
        }
        try { m.cancelConnect(ch, null) } catch (_: Exception) {}
        try {
            m.removeGroup(ch, object : WifiP2pManager.ActionListener {
                override fun onSuccess() { result?.success(null) }
                override fun onFailure(reason: Int) { result?.success(null) }
            })
        } catch (_: Exception) {
            result?.success(null)
        }
    }

    // ---------------------------------------------- join (sender side)

    private fun gatewayOf(cm: ConnectivityManager, network: Network): String? {
        try {
            val lp = cm.getLinkProperties(network) ?: return null
            for (r in lp.routes) {
                val g = r.gateway
                if (r.isDefaultRoute && g is Inet4Address) return g.hostAddress
            }
            if (Build.VERSION.SDK_INT >= 30) {
                lp.dhcpServerAddress?.hostAddress?.let { return it }
            }
            for (r in lp.routes) {
                val g = r.gateway
                if (g is Inet4Address && !g.isAnyLocalAddress) return g.hostAddress
            }
        } catch (_: Exception) {}
        return null
    }

    private fun joinNetwork(ssid: String, pass: String, security: String, timeoutMs: Int, result: MethodChannel.Result) {
        leaveNetwork()
        // The system "connect to this network" dialog scans for the network, which needs Nearby devices (13+) or
        // Location (12 and below). Ask first, then continue whatever the answer is.
        val needed = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES else Manifest.permission.ACCESS_FINE_LOCATION
        if (checkSelfPermission(needed) != PackageManager.PERMISSION_GRANTED) {
            pendingPerm = { _ -> doJoin(ssid, pass, security, timeoutMs, result) }
            requestPermissions(arrayOf(needed), 7)
            return
        }
        doJoin(ssid, pass, security, timeoutMs, result)
    }

    private fun doJoin(ssid: String, pass: String, security: String, timeoutMs: Int, result: MethodChannel.Result) {
        val cm = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        var replied = false
        fun once(v: Map<String, Any?>) {
            if (!replied) {
                replied = true
                reply(result, v)
            }
        }
        val wm0 = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
        if (!wm0.isWifiEnabled && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            once(mapOf("ok" to false, "error" to "wifi_off"))
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            joinLegacy(ssid, pass, security, timeoutMs, ::once)
            return
        }
        val b = WifiNetworkSpecifier.Builder().setSsid(ssid)
        if (pass.isNotEmpty()) {
            if (security == "WPA3") b.setWpa3Passphrase(pass) else b.setWpa2Passphrase(pass)
        }
        val req = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(b.build())
            .build()
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                // Route this app's sockets (UDP discovery + TCP transfer) over the hotspot.
                cm.bindProcessToNetwork(network)
                // The gateway address may not be populated yet; give it a moment.
                Handler(Looper.getMainLooper()).postDelayed({
                    once(mapOf("ok" to true, "gateway" to gatewayOf(cm, network)))
                }, 800)
            }

            override fun onUnavailable() {
                val lm = getSystemService(LOCATION_SERVICE) as LocationManager
                // Declined/ignored dialog, network not found (wrong band/out of range) or Location off.
                once(mapOf("ok" to false, "error" to if (!lm.isLocationEnabled) "location_off" else "unavailable"))
                leaveNetwork()
            }

            override fun onLost(network: Network) {
                cm.bindProcessToNetwork(null)
                runOnUiThread { channel?.invokeMethod("networkLost", null) }
            }
        }
        netCb = cb
        try {
            cm.requestNetwork(req, cb, timeoutMs)
        } catch (e: Exception) {
            once(mapOf("ok" to false, "error" to "unavailable", "message" to (e.message ?: "")))
        }
    }

    /** Android 8/9: no WifiNetworkSpecifier, so add a temporary network configuration and connect to it. */
    @Suppress("DEPRECATION")
    private fun joinLegacy(ssid: String, pass: String, security: String, timeoutMs: Int, once: (Map<String, Any?>) -> Unit) {
        try {
            val wm = applicationContext.getSystemService(WIFI_SERVICE) as WifiManager
            if (!wm.isWifiEnabled) wm.isWifiEnabled = true
            val cfg = WifiConfiguration()
            cfg.SSID = "\"" + ssid + "\""
            if (pass.isEmpty()) cfg.allowedKeyManagement.set(WifiConfiguration.KeyMgmt.NONE)
            else cfg.preSharedKey = "\"" + pass + "\""
            val id = wm.addNetwork(cfg)
            if (id < 0) { once(mapOf("ok" to false, "error" to "unavailable")); return }
            wm.disconnect()
            wm.enableNetwork(id, true)
            wm.reconnect()
            val h = Handler(Looper.getMainLooper())
            val t0 = System.currentTimeMillis()
            val poll = object : Runnable {
                override fun run() {
                    val info = wm.connectionInfo
                    if (info != null && info.ssid == "\"" + ssid + "\"" && info.ipAddress != 0) {
                        val gw = wm.dhcpInfo?.gateway ?: 0
                        val ip = if (gw == 0) null else "${gw and 0xff}.${(gw shr 8) and 0xff}.${(gw shr 16) and 0xff}.${(gw shr 24) and 0xff}"
                        once(mapOf("ok" to true, "gateway" to ip))
                    } else if (System.currentTimeMillis() - t0 > timeoutMs) {
                        once(mapOf("ok" to false, "error" to "unavailable"))
                    } else h.postDelayed(this, 700)
                }
            }
            h.postDelayed(poll, 700)
        } catch (e: Exception) {
            once(mapOf("ok" to false, "error" to "unavailable", "message" to (e.message ?: "")))
        }
    }

    private fun leaveNetwork() {
        val cm = getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager
        netCb?.let { try { cm.unregisterNetworkCallback(it) } catch (_: Exception) {} }
        netCb = null
        try { cm.bindProcessToNetwork(null) } catch (_: Exception) {}
    }
}
