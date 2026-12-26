package com.controlloremoto.mobile_controller_app

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * File e password sul telefono: scelta dei file con il selettore di Android,
 * salvataggio in Download e protezione delle password con il Keystore.
 * Nessun permesso di accesso alla memoria: l'app vede solo i file scelti.
 */
class PhoneTools(private val activity: Activity) {
    companion object {
        const val CHANNEL = "com.remotecontrol/phone_tools"
        const val REQ_PICK = 4702
        private const val KEY_ALIAS = "infinityremote_rubrica"
        private const val FOLDER = "InfinityRemote"
    }

    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val open = HashMap<Int, ParcelFileDescriptor>()
    private var nextHandle = 0
    private var pendingPick: MethodChannel.Result? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pick" -> pick(result)
            "deviceName" -> result.success(deviceName())
            "contact" -> result.success(
                contact(
                    call.argument<String>("kind") ?: "",
                    call.argument<String>("value") ?: "",
                )
            )
            "openReceived" -> result.success(openReceived(call.argument<String>("uri") ?: ""))
            "open" -> background(result) { openDocument(call.argument<String>("uri")!!) }
            "read" -> background(result) {
                read(
                    call.argument<Int>("handle")!!,
                    call.argument<Number>("offset")!!.toLong(),
                    call.argument<Int>("length")!!,
                )
            }
            "close" -> background(result) {
                open.remove(call.argument<Int>("handle")!!)?.close()
                true
            }
            "publish" -> background(result) {
                publish(
                    File(call.argument<String>("path")!!),
                    call.argument<String>("folder") ?: "",
                    call.argument<String>("name")!!,
                )
            }
            "protect" -> background(result) { protect(call.argument<ByteArray>("data")!!) }
            "unprotect" -> background(result) { unprotect(call.argument<ByteArray>("data")!!) }
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            val outcome = runCatching(work)
            main.post {
                outcome.fold(
                    { result.success(it) },
                    { result.error("PHONE_TOOLS", it.message ?: it.toString(), null) },
                )
            }
        }
    }

    private fun deviceName(): String =
        Settings.Global.getString(activity.contentResolver, "device_name")
            ?.takeIf { it.isNotBlank() } ?: "${Build.MANUFACTURER} ${Build.MODEL}"

    // --- Scelta dei file ---------------------------------------------------

    private fun pick(result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.success(emptyList<Any>())
            return
        }
        pendingPick = result
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                },
                REQ_PICK,
            )
        } catch (e: Exception) {
            pendingPick = null
            result.error("PHONE_TOOLS", e.message, null)
        }
    }

    fun onPicked(resultCode: Int, data: Intent?) {
        val result = pendingPick ?: return
        pendingPick = null
        val uris = ArrayList<Uri>()
        if (resultCode == Activity.RESULT_OK && data != null) {
            val clip = data.clipData
            if (clip != null) {
                for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
            } else {
                data.data?.let { uris.add(it) }
            }
        }
        background(result) { uris.mapNotNull { runCatching { describe(it) }.getOrNull() } }
    }

    private fun describe(uri: Uri): Map<String, Any> {
        var name = uri.lastPathSegment ?: "file"
        activity.contentResolver.query(uri, null, null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (i >= 0 && !c.isNull(i)) name = c.getString(i)
            }
        }
        val size = activity.contentResolver.openFileDescriptor(uri, "r")!!.use { it.statSize }
        if (size >= 0) return mapOf("uri" to uri.toString(), "name" to name, "size" to size)
        // File ancora nel cloud, senza dimensione: se ne fa una copia.
        val copy = File.createTempFile("invio", null, activity.cacheDir)
        activity.contentResolver.openInputStream(uri)!!.use { input ->
            copy.outputStream().use { input.copyTo(it) }
        }
        return mapOf(
            "uri" to Uri.fromFile(copy).toString(),
            "name" to name,
            "size" to copy.length(),
        )
    }

    private fun openDocument(uri: String): Int {
        val fd = activity.contentResolver.openFileDescriptor(Uri.parse(uri), "r")!!
        open[++nextHandle] = fd
        return nextHandle
    }

    private fun read(handle: Int, offset: Long, length: Int): ByteArray {
        val fd = open[handle] ?: throw IllegalStateException("file chiuso")
        val buffer = ByteBuffer.allocate(length)
        // Lo stream non va chiuso: chiuderebbe anche il descrittore.
        val channel = FileInputStream(fd.fileDescriptor).channel
        while (buffer.hasRemaining()) {
            if (channel.read(buffer, offset + buffer.position()) < 0) break
        }
        return buffer.array().copyOf(buffer.position())
    }

    // --- File ricevuti -----------------------------------------------------

    private fun publish(file: File, folder: String, name: String): Map<String, String> {
        val sub = listOf(FOLDER, folder).filter { it.isNotEmpty() }.joinToString("/")
        val mime = MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
            ?: "application/octet-stream"
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val dir = File(activity.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), sub)
            dir.mkdirs()
            var target = File(dir, name)
            var n = 1
            while (target.exists()) {
                target = File(dir, "${name.substringBeforeLast('.')} (${n++}).${name.substringAfterLast('.')}")
            }
            file.copyTo(target)
            file.delete()
            return mapOf("label" to target.path, "uri" to "")
        }
        val resolver = activity.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(
                MediaStore.MediaColumns.RELATIVE_PATH,
                "${Environment.DIRECTORY_DOWNLOADS}/$sub",
            )
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Download non disponibile")
        try {
            resolver.openOutputStream(uri)!!.use { out ->
                file.inputStream().use { it.copyTo(out, 256 * 1024) }
            }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
        file.delete()
        return mapOf("label" to "Download/$sub/$name", "uri" to uri.toString())
    }

    private fun openReceived(uri: String): Boolean = try {
        val parsed = Uri.parse(uri)
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(parsed, activity.contentResolver.getType(parsed))
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        )
        true
    } catch (_: Exception) {
        false
    }

    /** Compone il numero o apre la posta: non chiama e non manda da solo. */
    private fun contact(kind: String, value: String): Boolean {
        if (value.isEmpty()) return false
        val intent = when (kind) {
            "tel" -> Intent(Intent.ACTION_DIAL, Uri.fromParts("tel", value, null))
            "mailto" -> Intent(Intent.ACTION_SENDTO, Uri.fromParts("mailto", value, null))
            else -> return false
        }
        return try {
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    // --- Password salvate --------------------------------------------------

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build()
            )
            generateKey()
        }
    }

    private fun protect(data: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        return byteArrayOf(cipher.iv.size.toByte()) + cipher.iv + cipher.doFinal(data)
    }

    private fun unprotect(data: ByteArray): ByteArray {
        val ivSize = data[0].toInt()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            key(),
            GCMParameterSpec(128, data, 1, ivSize),
        )
        return cipher.doFinal(data, 1 + ivSize, data.size - 1 - ivSize)
    }

    fun dispose() {
        io.execute {
            open.values.forEach { runCatching { it.close() } }
            open.clear()
        }
        io.shutdown()
    }
}
