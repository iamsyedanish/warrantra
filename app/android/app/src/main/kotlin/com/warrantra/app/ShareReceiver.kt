package com.warrantra.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Photos and PDFs shared to Warrantra from other apps (Gmail, Photos, Files,
 * a shop's app). Each file is copied into the app's cache, because the other
 * app's permission to read it ends with the share. Dart takes the list with
 * "take" and is told about later shares with "shared".
 */
class ShareReceiver(private val context: Context, private val channel: MethodChannel) {
    private val pending = mutableListOf<Map<String, Any?>>()
    private var skipped = 0
    private var busy = 0
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "take" -> {
                    val out = mapOf("files" to pending.toList(), "skipped" to skipped, "busy" to (busy > 0))
                    pending.clear()
                    skipped = 0
                    result.success(out)
                }
                "pending" -> result.success(pending.size + skipped + busy)
                else -> result.notImplemented()
            }
        }
    }

    /** True when [intent] was a share (it is then handled here). */
    fun handle(intent: Intent?): Boolean {
        if (intent == null) return false
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(stream(intent))
            Intent.ACTION_SEND_MULTIPLE -> streams(intent)
            else -> return false
        }
        if (uris.isEmpty()) return false
        val fallbackMime = intent.type
        busy++
        io.execute {
            val files = mutableListOf<Map<String, Any?>>()
            var extra = 0
            for ((i, uri) in uris.withIndex()) {
                if (i >= MAX_FILES) { extra++; continue }
                files.add(copy(uri, fallbackMime))
            }
            main.post {
                pending.addAll(files)
                skipped += extra
                busy--
                channel.invokeMethod("shared", null)
            }
        }
        return true
    }

    private fun copy(uri: Uri, fallbackMime: String?): Map<String, Any?> {
        val resolver = context.contentResolver
        var name: String? = null
        var size: Long = -1
        try {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val n = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val s = c.getColumnIndex(OpenableColumns.SIZE)
                    if (n >= 0 && !c.isNull(n)) name = c.getString(n)
                    if (s >= 0 && !c.isNull(s)) size = c.getLong(s)
                }
            }
        } catch (_: Exception) {}
        val mime = resolver.getType(uri) ?: fallbackMime
        val display = (name ?: uri.lastPathSegment ?: "Shared file").substringAfterLast('/')
        // Too big to keep: say so without copying it.
        if (size > MAX_BYTES) return mapOf("name" to display, "mime" to mime, "size" to size, "path" to null)
        return try {
            val dir = File(context.cacheDir, "shared").apply { mkdirs() }
            val out = File(dir, "${UUID.randomUUID()}-${display.replace(Regex("[^A-Za-z0-9._ -]"), "_").take(80)}")
            var copied = 0L
            resolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { o ->
                    val buf = ByteArray(64 * 1024)
                    while (true) {
                        val r = input.read(buf)
                        if (r < 0) break
                        copied += r
                        if (copied > MAX_BYTES) break
                        o.write(buf, 0, r)
                    }
                }
            } ?: throw IllegalStateException("no stream")
            if (copied > MAX_BYTES) {
                out.delete()
                mapOf("name" to display, "mime" to mime, "size" to copied, "path" to null)
            } else {
                mapOf("name" to display, "mime" to mime, "size" to copied, "path" to out.absolutePath)
            }
        } catch (_: Exception) {
            mapOf("name" to display, "mime" to mime, "size" to size, "path" to null, "unreadable" to true)
        }
    }

    @Suppress("DEPRECATION")
    private fun stream(intent: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri

    @Suppress("DEPRECATION")
    private fun streams(intent: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM))?.toList() ?: emptyList()

    companion object {
        const val MAX_FILES = 10
        // A little over the app's 10 MB limit, so Dart can tell "too big" apart.
        const val MAX_BYTES = 10L * 1024 * 1024 + 1
    }
}
