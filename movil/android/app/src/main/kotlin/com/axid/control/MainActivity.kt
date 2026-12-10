package com.axid.control

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.OpenableColumns
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var pendingShare: HashMap<String, String>? = null
    private var pickResult: MethodChannel.Result? = null
    private var permResult: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())

    companion object {
        private const val PICK = 4101
        private const val PERM = 4102
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "control/native").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getShared" -> {
                        result.success(pendingShare)
                        pendingShare = null
                    }
                    "startService" -> {
                        @Suppress("UNCHECKED_CAST")
                        val args = call.arguments as Map<String, Any?>
                        ControlService.saveConfig(this, args)
                        // Los datos se guardan siempre (los usan los botones rápidos y el widget),
                        // pero el servicio solo se queda en marcha si está activado el segundo plano.
                        if (args["background"] == true) ControlService.start(this)
                        else stopService(android.content.Intent(this, ControlService::class.java))
                        result.success(true)
                    }
                    "stopService" -> {
                        ControlService.stop(this)
                        result.success(true)
                    }
                    "serviceRunning" -> result.success(ControlService.running)
                    "requestNotifications" -> requestNotifications(result)
                    "batteryUnrestricted" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "askBatteryUnrestricted" -> {
                        askBattery()
                        result.success(true)
                    }
                    "pickFile" -> pickFile(result, "*/*")
                    "pickImage" -> pickFile(result, "image/*")
                    "shareText" -> {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                        }
                        startActivity(Intent.createChooser(send, "Abrir en el PC"))
                        result.success(true)
                    }
                    "deviceInfo" -> result.success("${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE}")
                    "compressImage" -> {
                        val path = call.argument<String>("path")!!
                        Thread {
                            try {
                                val bytes = compressImage(File(path))
                                main.post { result.success(bytes) }
                            } catch (e: Exception) {
                                main.post { result.error("img", "Eso no parece una imagen.", null) }
                            }
                        }.start()
                    }
                    "vibrate" -> result.success(true)
                    "tempDir" -> result.success(File(cacheDir, "bajadas").apply { mkdirs() }.absolutePath)
                    "saveToDownloads" -> {
                        val path = call.argument<String>("path")!!
                        val name = call.argument<String>("name")!!
                        Thread {
                            try {
                                val uri = saveToDownloads(File(path), name)
                                main.post { result.success(uri) }
                            } catch (e: Exception) {
                                main.post { result.error("save", e.message, null) }
                            }
                        }.start()
                    }
                    "audioStart" -> {
                        PcAudio.start(call.argument<String>("url")!!)
                        result.success(true)
                    }
                    "audioStop" -> {
                        PcAudio.stopByUser()
                        result.success(true)
                    }
                    "audioState" -> result.success(mapOf("playing" to PcAudio.playing, "error" to PcAudio.error))
                    "saveToGallery" -> {
                        val path = call.argument<String>("path")!!
                        val name = call.argument<String>("name")!!
                        Thread {
                            try {
                                val uri = saveToGallery(File(path), name)
                                main.post { result.success(uri) }
                            } catch (e: Exception) {
                                main.post { result.error("save", e.message, null) }
                            }
                        }.start()
                    }
                    "openFile" -> {
                        try {
                            openFile(Uri.parse(call.argument<String>("uri")!!), call.argument<String>("name") ?: "")
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("open", "No hay ninguna app para abrir este archivo.", null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) readShare(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readShare(intent)
        pendingShare?.let {
            channel?.invokeMethod("onShared", it)
            pendingShare = null
        }
    }

    // ── Compartir › control ─────────────────────────────────────
    private fun readShare(i: Intent?) {
        if (i?.action != Intent.ACTION_SEND) return
        val type = i.type ?: return
        val text = i.getStringExtra(Intent.EXTRA_TEXT)
        val uri: Uri? = if (Build.VERSION.SDK_INT >= 33) {
            i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
        }
        if (uri == null && text != null) {
            pendingShare = hashMapOf("type" to "text", "value" to text)
            return
        }
        if (uri == null) return
        // Copia en segundo plano (un vídeo grande bloquearía la app).
        Thread {
            try {
                val name = displayName(uri) ?: "compartido_${System.currentTimeMillis()}"
                val f = copyToCache(uri, name)
                val item = hashMapOf("type" to "file", "path" to f.absolutePath, "name" to name, "mime" to type)
                main.post {
                    val ch = channel
                    if (ch != null) ch.invokeMethod("onShared", item) else pendingShare = item
                }
            } catch (_: Exception) {
            }
        }.start()
    }

    private fun displayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return uri.lastPathSegment
    }

    private fun copyToCache(uri: Uri, name: String): File {
        val dir = File(cacheDir, "enviar").apply { mkdirs() }
        val safe = name.replace(Regex("[\\\\/:*?\"<>|]"), "_")
        val f = File(dir, safe)
        contentResolver.openInputStream(uri)?.use { input -> f.outputStream().use { input.copyTo(it) } }
        return f
    }

    // ── Elegir archivo ──────────────────────────────────────────
    @Suppress("DEPRECATION")
    /** Captura para un reporte: JPEG de como mucho 1600 px de lado. */
    private fun compressImage(src: File): ByteArray {
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(src.absolutePath, o)
        if (o.outWidth <= 0) throw IllegalArgumentException("no es imagen")
        var sample = 1
        while (maxOf(o.outWidth, o.outHeight) / sample > 3200) sample *= 2
        val bmp = android.graphics.BitmapFactory.decodeFile(src.absolutePath, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
            ?: throw IllegalArgumentException("no es imagen")
        val scale = minOf(1f, 1600f / maxOf(bmp.width, bmp.height))
        val out = if (scale < 1f) android.graphics.Bitmap.createScaledBitmap(bmp, (bmp.width * scale).toInt(), (bmp.height * scale).toInt(), true) else bmp
        val buf = java.io.ByteArrayOutputStream()
        out.compress(android.graphics.Bitmap.CompressFormat.JPEG, 82, buf)
        return buf.toByteArray()
    }

    private fun pickFile(result: MethodChannel.Result, mime: String) {
        pickResult = result
        val i = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = mime
        }
        startActivityForResult(i, PICK)
    }

    @Deprecated("API antigua pero estable")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK) return
        val r = pickResult ?: return
        pickResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            r.success(null)
            return
        }
        Thread {
            try {
                val name = displayName(uri) ?: "archivo"
                val f = copyToCache(uri, name)
                main.post { r.success(hashMapOf("path" to f.absolutePath, "name" to name, "size" to f.length())) }
            } catch (e: Exception) {
                main.post { r.error("pick", e.message, null) }
            }
        }.start()
    }

    // ── Guardar en Descargas ────────────────────────────────────
    private fun mimeOf(name: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
    }

    private fun saveToGallery(src: File, name: String): String {
        if (Build.VERSION.SDK_INT < 29) return saveToDownloads(src, name)
        val images = android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, name)
            put(android.provider.MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(android.provider.MediaStore.Images.Media.RELATIVE_PATH, "Pictures/control")
            put(android.provider.MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(images, values)
            ?: throw IllegalStateException("No se pudo guardar en la galería")
        contentResolver.openOutputStream(uri)?.use { out -> src.inputStream().use { it.copyTo(out) } }
        values.clear()
        values.put(android.provider.MediaStore.Images.Media.IS_PENDING, 0)
        contentResolver.update(uri, values, null, null)
        return uri.toString()
    }

    private fun saveToDownloads(src: File, name: String): String {
        if (Build.VERSION.SDK_INT >= 29) {
            val values = android.content.ContentValues().apply {
                put(android.provider.MediaStore.Downloads.DISPLAY_NAME, name)
                put(android.provider.MediaStore.Downloads.MIME_TYPE, mimeOf(name))
                put(android.provider.MediaStore.Downloads.RELATIVE_PATH, "Download/control")
                put(android.provider.MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(android.provider.MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("No se pudo crear el archivo en Descargas")
            contentResolver.openOutputStream(uri)?.use { out -> src.inputStream().use { it.copyTo(out) } }
            values.clear()
            values.put(android.provider.MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            src.delete()
            return uri.toString()
        }
        val dir = File(getExternalFilesDir(null), "control").apply { mkdirs() }
        val dest = File(dir, name)
        src.copyTo(dest, overwrite = true)
        src.delete()
        return Uri.fromFile(dest).toString()
    }

    private fun openFile(uri: Uri, name: String) {
        val i = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeOf(name))
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(Intent.createChooser(i, "Abrir con").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    // ── Permisos ────────────────────────────────────────────────
    private fun requestNotifications(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        permResult = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERM)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERM) {
            permResult?.success(grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED)
            permResult = null
        }
    }

    @SuppressLint("BatteryLife")
    private fun askBattery() {
        try {
            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName")))
        } catch (_: Exception) {
            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
        }
    }
}
