package com.coupleaudiopair.couple_audio_pair

import android.Manifest
import android.content.ComponentName
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Must match the activity-alias names in AndroidManifest.xml.
    private val variants = listOf("cap", "sunset", "ocean", "violet", "emerald", "crimson", "gold", "mono")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cap/app_icon")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setIcon" -> {
                        val id = call.argument<String>("id")
                        if (id == null || id !in variants) {
                            result.error("bad_icon", "Unknown icon $id", null)
                        } else {
                            setIcon(id)
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cap/net")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "multicast" -> { setMulticast(call.argument<Boolean>("on") == true); result.success(null) }
                    "awake" -> {
                        setAwake(call.argument<Boolean>("on") == true,
                                 call.argument<Boolean>("screen") == true,
                                 call.argument<String>("text") ?: "Cap is connected over Wi-Fi")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "cap/media")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(hasMediaPermission())
                    "requestPermission" -> requestMediaPermission(result)
                    "openSettings" -> {
                        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null)))
                        result.success(null)
                    }
                    "query" -> background(result) { queryMedia() }
                    "thumbnail" -> {
                        val id = (call.argument<Number>("id") ?: 0).toLong()
                        val audio = call.argument<Boolean>("audio") ?: false
                        background(result) { thumbnail(id, audio) }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // Join over Wi-Fi: Android drops broadcast packets unless a multicast
    // lock is held while Cap is looking for other devices.
    private var multicastLock: WifiManager.MulticastLock? = null

    private fun setMulticast(on: Boolean) {
        if (on) {
            if (multicastLock?.isHeld == true) return
            val wifi = applicationContext.getSystemService(WIFI_SERVICE) as? WifiManager ?: return
            multicastLock = wifi.createMulticastLock("cap-discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
        } else {
            multicastLock?.let { if (it.isHeld) it.release() }
            multicastLock = null
        }
    }

    // While sharing or listening: a media-playback service keeps Cap running
    // (screen off, other app in front) with CPU and Wi-Fi awake. The sharing
    // phone also keeps its screen on.
    private fun setAwake(on: Boolean, screen: Boolean, text: String) {
        if (on) {
            if (screen) window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4721)
            }
            KeepAliveService.start(this, text)
        } else {
            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            KeepAliveService.stop(this)
        }
    }

    override fun onDestroy() {
        setAwake(false, false, "")
        setMulticast(false)
        super.onDestroy()
    }

    // ------------------------------------------------------- media library
    private val io = Executors.newFixedThreadPool(3)
    private val main = Handler(Looper.getMainLooper())
    private var pendingPermission: MethodChannel.Result? = null

    private fun background(result: MethodChannel.Result, job: () -> Any?) {
        io.execute {
            val r = try { Result.success(job()) } catch (e: Exception) { Result.failure(e) }
            main.post {
                r.fold({ result.success(it) }, { result.error("media", it.message, null) })
            }
        }
    }

    private val mediaPermissions: Array<String>
        get() = if (Build.VERSION.SDK_INT >= 33)
            arrayOf(Manifest.permission.READ_MEDIA_VIDEO, Manifest.permission.READ_MEDIA_AUDIO)
        else arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)

    private fun hasMediaPermission(): Boolean {
        val granted = mediaPermissions.any { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }
        // Android 14 "Allow limited access" also lets us list the chosen videos.
        val partial = Build.VERSION.SDK_INT >= 34 &&
            checkSelfPermission(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED) == PackageManager.PERMISSION_GRANTED
        return granted || partial
    }

    private fun requestMediaPermission(result: MethodChannel.Result) {
        if (hasMediaPermission()) return result.success(true)
        pendingPermission?.success(false)
        pendingPermission = result
        val perms = if (Build.VERSION.SDK_INT >= 34)
            mediaPermissions + Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED else mediaPermissions
        requestPermissions(perms, 4711)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 4711) {
            pendingPermission?.success(hasMediaPermission())
            pendingPermission = null
        }
    }

    private fun queryMedia(): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        fun scan(collection: Uri, audio: Boolean) {
            val cols = arrayOf(
                MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DATA, MediaStore.MediaColumns.SIZE,
                MediaStore.MediaColumns.DATE_MODIFIED, "duration")
            val where = if (audio) "${MediaStore.Audio.Media.IS_MUSIC} != 0" else null
            contentResolver.query(collection, cols, where, null, null)?.use { c ->
                val iId = c.getColumnIndexOrThrow(cols[0]); val iPath = c.getColumnIndexOrThrow(cols[1])
                val iSize = c.getColumnIndexOrThrow(cols[2]); val iMod = c.getColumnIndexOrThrow(cols[3])
                val iDur = c.getColumnIndex("duration")
                while (c.moveToNext()) {
                    val id = c.getLong(iId)
                    out.add(mapOf(
                        "id" to id,
                        "path" to c.getString(iPath),
                        "size" to c.getLong(iSize),
                        "modified" to c.getLong(iMod),
                        "duration" to (if (iDur >= 0) c.getLong(iDur) else 0L),
                        "audio" to audio,
                        "uri" to ContentUris.withAppendedId(collection, id).toString(),
                    ))
                }
            }
        }
        scan(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, false)
        scan(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, true)
        return out
    }

    @Suppress("DEPRECATION")
    private fun thumbnail(id: Long, audio: Boolean): ByteArray? {
        val bmp: Bitmap? = if (Build.VERSION.SDK_INT >= 29) {
            val base = if (audio) MediaStore.Audio.Media.EXTERNAL_CONTENT_URI else MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            try { contentResolver.loadThumbnail(ContentUris.withAppendedId(base, id), Size(320, 180), null) }
            catch (_: Exception) { null }
        } else if (!audio) {
            MediaStore.Video.Thumbnails.getThumbnail(contentResolver, id, MediaStore.Video.Thumbnails.MINI_KIND, null)
        } else null
        bmp ?: return null
        val buf = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.JPEG, 80, buf)
        return buf.toByteArray()
    }

    private fun alias(id: String) =
        ComponentName(this, "${MainActivity::class.java.`package`!!.name}.Icon${id.replaceFirstChar { it.uppercase() }}")

    private fun setIcon(id: String) {
        val pm = packageManager
        val enabled = PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        val disabled = PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        val target = alias(id)
        if (pm.getComponentEnabledSetting(target) == enabled ||
            (id == "cap" && variants.none { pm.getComponentEnabledSetting(alias(it)) == enabled })) {
            return // already showing this icon
        }
        // Enable the new icon first so the app always has a launcher entry.
        pm.setComponentEnabledSetting(target, enabled, PackageManager.DONT_KILL_APP)
        for (v in variants) {
            if (v != id) pm.setComponentEnabledSetting(alias(v), disabled, PackageManager.DONT_KILL_APP)
        }
    }
}
