package com.powerpdf.reader

import android.app.Activity
import android.content.ContentUris
import android.content.Intent
import android.database.Cursor
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.powerpdf.reader/intent"
    private val REQ_PICK_PDF = 9101
    private val REQ_CREATE_PDF_COPY = 9102

    private var initialDocPayload: Map<String, Any?>? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingSaveCopyResult: MethodChannel.Result? = null
    private var pendingCopySourcePath: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableHighRefreshRate()
        handleIncomingIntent(intent)
    }

    /**
     * تمكين أعلى معدل تحديث للشاشة متاح على الجهاز (90Hz / 120Hz / 144Hz)
     */
    private fun enableHighRefreshRate() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val display = display
            if (display != null) {
                val modes = display.supportedModes
                if (modes.isNotEmpty()) {
                    var maxRateMode = modes[0]
                    for (mode in modes) {
                        if (mode.refreshRate > maxRateMode.refreshRate) {
                            maxRateMode = mode
                        }
                    }
                    val layoutParams = window.attributes
                    layoutParams.preferredDisplayModeId = maxRateMode.modeId
                    window.attributes = layoutParams
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = resolveIntentDocument(intent)
        if (payload != null) {
            initialDocPayload = payload
            flutterEngine?.let { engine ->
                MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
                    .invokeMethod("onPdfOpened", payload)
            }
        }
    }

    private fun handleIncomingIntent(intent: Intent?) {
        initialDocPayload = resolveIntentDocument(intent)
    }

    private fun resolveIntentDocument(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action
        val type = intent.type
        if ((Intent.ACTION_VIEW == action || Intent.ACTION_EDIT == action) &&
            (type == "application/pdf" || intent.data?.toString()?.endsWith(".pdf", true) == true)
        ) {
            val uri = intent.data ?: return null
            val hasWriteFlag = (intent.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != 0
            return resolvePdfUri(uri, grantWriteHint = hasWriteFlag)
        }
        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialPdfDocument" -> {
                    result.success(initialDocPayload)
                    initialDocPayload = null
                }

                "pickPdfDocument" -> {
                    if (pendingPickResult != null) {
                        result.error("PICK_IN_PROGRESS", "يوجد مستعرض ملفات مفتوح بالفعل", null)
                        return@setMethodCallHandler
                    }
                    pendingPickResult = result
                    val pickIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/pdf"
                        addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                        )
                    }
                    startActivityForResult(pickIntent, REQ_PICK_PDF)
                }

                "resolveContentUri" -> {
                    val uriStr = call.argument<String>("uri")
                    if (uriStr.isNullOrBlank()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    try {
                        val payload = resolvePdfUri(Uri.parse(uriStr), grantWriteHint = false)
                        result.success(payload)
                    } catch (e: Exception) {
                        result.error("RESOLVE_FAILED", e.message, null)
                    }
                }

                "syncFileToContentUri" -> {
                    val localPath = call.argument<String>("localPath")
                    val uriStr = call.argument<String>("uri")
                    if (localPath.isNullOrBlank() || uriStr.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "المسار أو الرابط غير صالح", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val ok = writeLocalFileToUri(File(localPath), Uri.parse(uriStr))
                        if (ok) {
                            try {
                                val marker = dirtyMarkerFor(localPath)
                                if (marker.exists()) marker.delete()
                            } catch (_: Exception) {}
                            result.success(true)
                        } else {
                            result.error("WRITE_DENIED", "تعذر الكتابة إلى الملف الأصلي عبر مزود النظام", null)
                        }
                    } catch (e: SecurityException) {
                        result.error("READ_ONLY", "الملف مفتوح بصلاحية القراءة فقط ولا يسمح بالتعديل المباشر", null)
                    } catch (e: Exception) {
                        result.error("WRITE_FAILED", e.message ?: "خطأ غير متوقع أثناء الكتابة", null)
                    }
                }

                "setWorkingCopyDirty" -> {
                    val localPath = call.argument<String>("localPath")
                    val dirty = call.argument<Boolean>("dirty") ?: false
                    if (!localPath.isNullOrBlank()) {
                        try {
                            val workingDir = File(filesDir, "saf_working")
                            val workingCanonical = workingDir.canonicalPath
                            val targetCanonical = File(localPath).canonicalPath
                            val marker = dirtyMarkerFor(localPath)
                            if (dirty) {
                                if (targetCanonical.startsWith("$workingCanonical${File.separator}")) {
                                    marker.parentFile?.let { if (!it.exists()) it.mkdirs() }
                                    marker.writeText("1")
                                }
                            } else {
                                if (marker.exists()) marker.delete()
                            }
                        } catch (_: Exception) {}
                    }
                    result.success(true)
                }

                "saveCopyViaSaf" -> {
                    val localPath = call.argument<String>("localPath")
                    val suggestedName = call.argument<String>("suggestedName") ?: "edited_document.pdf"
                    if (localPath.isNullOrBlank() || !File(localPath).exists()) {
                        result.error("FILE_MISSING", "الملف المحلي غير موجود", null)
                        return@setMethodCallHandler
                    }
                    if (pendingSaveCopyResult != null) {
                        result.error("SAVE_IN_PROGRESS", "عملية حفظ أخرى قيد التنفيذ", null)
                        return@setMethodCallHandler
                    }
                    pendingSaveCopyResult = result
                    pendingCopySourcePath = localPath
                    val createIntent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "application/pdf"
                        putExtra(Intent.EXTRA_TITLE, suggestedName)
                    }
                    startActivityForResult(createIntent, REQ_CREATE_PDF_COPY)
                }

                else -> result.notImplemented()
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == REQ_PICK_PDF) {
            val res = pendingPickResult
            pendingPickResult = null
            if (res == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                res.success(null)
                return
            }

            val uri = data.data!!
            try {
                val takeFlags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                contentResolver.takePersistableUriPermission(uri, takeFlags)
            } catch (_: Exception) {
                try {
                    contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                } catch (_: Exception) {}
            }

            val hasWriteFlag = (data.flags and Intent.FLAG_GRANT_WRITE_URI_PERMISSION) != 0
            val payload = resolvePdfUri(uri, grantWriteHint = hasWriteFlag)
            res.success(payload)
            return
        }

        if (requestCode == REQ_CREATE_PDF_COPY) {
            val res = pendingSaveCopyResult
            val srcPath = pendingCopySourcePath
            pendingSaveCopyResult = null
            pendingCopySourcePath = null
            if (res == null) return

            if (resultCode != Activity.RESULT_OK || data?.data == null || srcPath == null) {
                res.success(null)
                return
            }

            val destUri = data.data!!
            try {
                try {
                    contentResolver.takePersistableUriPermission(
                        destUri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (_: Exception) {}

                val copied = writeLocalFileToUri(File(srcPath), destUri)
                if (copied) {
                    res.success(resolvePdfUri(destUri, grantWriteHint = true))
                } else {
                    res.error("COPY_FAILED", "تعذر حفظ النسخة في المسار المختار", null)
                }
            } catch (e: Exception) {
                res.error("COPY_FAILED", e.message, null)
            }
        }
    }

    private fun resolvePdfUri(uri: Uri, grantWriteHint: Boolean): Map<String, Any?>? {
        val displayName = queryDisplayName(uri) ?: "Document.pdf"

        if (uri.scheme == "file") {
            val p = uri.path ?: return null
            val f = File(p)
            return mapOf(
                "path" to p,
                "name" to f.name,
                "sourceUri" to null,
                "isWritable" to (f.exists() && f.canWrite())
            )
        }

        val realPath = resolveRealPathFromUri(uri)
        if (realPath != null) {
            val f = File(realPath)
            if (f.exists() && f.canRead()) {
                if (f.canWrite()) {
                    // لدينا وصول مباشر بالكتابة إلى الملف الحقيقي على الذاكرة
                    return mapOf(
                        "path" to realPath,
                        "name" to displayName,
                        "sourceUri" to null,
                        "isWritable" to true
                    )
                }
                // إذا لم تكن صلاحية الكتابة المباشرة مفعلة ولكن SAF قابل للكتابة، نستخدم نسخة عمل مرتبطة بالـ URI
                val safWritable = grantWriteHint || canWriteContentUri(uri)
                if (!safWritable) {
                    return mapOf(
                        "path" to realPath,
                        "name" to displayName,
                        "sourceUri" to null,
                        "isWritable" to false
                    )
                }
            }
        }

        // نسخ الملف من الـ Content URI إلى مجلد العمل مع الاحتفاظ بالرابط الأصلي للمزامنة عند الحفظ
        val workingFile = copyUriToWorkingFile(uri, displayName) ?: return null
        val safWritable = grantWriteHint || canWriteContentUri(uri)
        return mapOf(
            "path" to workingFile.absolutePath,
            "name" to displayName,
            "sourceUri" to uri.toString(),
            "isWritable" to safWritable
        )
    }

    private fun canWriteContentUri(uri: Uri): Boolean {
        try {
            val persisted = contentResolver.persistedUriPermissions.any {
                it.uri == uri && it.isWritePermission
            }
            if (persisted) return true

            if (DocumentsContract.isDocumentUri(this, uri)) {
                contentResolver.query(
                    uri,
                    arrayOf(DocumentsContract.Document.COLUMN_FLAGS),
                    null,
                    null,
                    null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)
                        if (idx != -1) {
                            val flags = cursor.getInt(idx)
                            if ((flags and DocumentsContract.Document.FLAG_SUPPORTS_WRITE) != 0) {
                                return true
                            }
                        }
                    }
                }
            }
        } catch (_: Exception) {}
        return false
    }

    private fun writeLocalFileToUri(sourceFile: File, destUri: Uri): Boolean {
        if (!sourceFile.exists()) return false
        val modes = listOf("rwt", "wt", "w")
        var lastError: Exception? = null

        for (mode in modes) {
            try {
                contentResolver.openFileDescriptor(destUri, mode)?.use { pfd ->
                    FileInputStream(sourceFile).use { input ->
                        FileOutputStream(pfd.fileDescriptor).use { output ->
                            val channel = output.channel
                            channel.position(0)
                            input.copyTo(output)
                            output.flush()
                            channel.truncate(sourceFile.length())
                            pfd.fileDescriptor.sync()
                        }
                    }
                    return true
                }
            } catch (e: SecurityException) {
                throw e
            } catch (e: Exception) {
                lastError = e
            }
        }

        // محاولة أخيرة عبر openOutputStream
        try {
            contentResolver.openOutputStream(destUri, "wt")?.use { output ->
                FileInputStream(sourceFile).use { input ->
                    input.copyTo(output)
                    output.flush()
                }
                return true
            }
        } catch (e: SecurityException) {
            throw e
        } catch (e: Exception) {
            if (lastError != null) throw lastError else throw e
        }
        return false
    }

    private fun dirtyMarkerFor(path: String): File = File("$path.dirty")

    private fun copyUriToWorkingFile(uri: Uri, displayName: String): File? {
        val workingDir = File(filesDir, "saf_working")
        if (!workingDir.exists()) workingDir.mkdirs()

        val digest = MessageDigest.getInstance("SHA-256")
            .digest(uri.toString().toByteArray())
            .take(8)
            .joinToString("") { "%02x".format(it) }
        val safeName = displayName.replace(Regex("[^a-zA-Z0-9._-]"), "_")
        val destFile = File(workingDir, "${digest}_$safeName")

        if (destFile.exists() && dirtyMarkerFor(destFile.absolutePath).exists()) {
            return destFile
        }

        return try {
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output)
                    output.flush()
                }
            } ?: return null
            destFile
        } catch (_: Exception) {
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        if (uri.scheme == "file") return uri.lastPathSegment
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx != -1) {
                        val name = cursor.getString(idx)
                        if (!name.isNullOrBlank()) return name
                    }
                }
            }
        } catch (_: Exception) {}
        return uri.lastPathSegment
    }

    private fun resolveRealPathFromUri(uri: Uri): String? {
        try {
            if (DocumentsContract.isDocumentUri(this, uri)) {
                val authority = uri.authority
                val docId = DocumentsContract.getDocumentId(uri)

                if (authority == "com.android.externalstorage.documents") {
                    val split = docId.split(":")
                    val type = split[0]
                    val relPath = if (split.size > 1) split[1] else ""
                    if ("primary".equals(type, ignoreCase = true)) {
                        return if (relPath.isEmpty()) {
                            Environment.getExternalStorageDirectory().absolutePath
                        } else {
                            "${Environment.getExternalStorageDirectory().absolutePath}/$relPath"
                        }
                    }
                } else if (authority == "com.android.providers.downloads.documents") {
                    if (docId.startsWith("raw:")) {
                        return docId.removePrefix("raw:")
                    }
                    val cleanId = docId.removePrefix("msf:").toLongOrNull()
                    if (cleanId != null) {
                        val contentUri = ContentUris.withAppendedId(
                            Uri.parse("content://downloads/public_downloads"),
                            cleanId
                        )
                        val dataPath = getDataColumn(contentUri, null, null)
                        if (dataPath != null) return dataPath
                    }
                } else if (authority == "com.android.providers.media.documents") {
                    val split = docId.split(":")
                    if (split.size >= 2) {
                        val contentUri = MediaStore.Files.getContentUri("external")
                        val selection = "_id=?"
                        val args = arrayOf(split[1])
                        val dataPath = getDataColumn(contentUri, selection, args)
                        if (dataPath != null) return dataPath
                    }
                }
            }

            if ("content".equals(uri.scheme, ignoreCase = true)) {
                return getDataColumn(uri, null, null)
            }
        } catch (_: Exception) {}
        return null
    }

    private fun getDataColumn(uri: Uri, selection: String?, selectionArgs: Array<String>?): String? {
        var cursor: Cursor? = null
        val projection = arrayOf("_data")
        try {
            cursor = contentResolver.query(uri, projection, selection, selectionArgs, null)
            if (cursor != null && cursor.moveToFirst()) {
                val index = cursor.getColumnIndex("_data")
                if (index != -1) {
                    val path = cursor.getString(index)
                    if (!path.isNullOrBlank() && path.startsWith("/")) {
                        return path
                    }
                }
            }
        } catch (_: Exception) {
        } finally {
            cursor?.close()
        }
        return null
    }
}
