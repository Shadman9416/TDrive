package com.jeetraj.tdrive_flutter

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.jeetraj.tdrive/folder_saf"
        private const val REQ_OPEN_TREE = 4109
        private const val STAGE_DIR_NAME = "tdrive_folder_stage"
        private const val MAX_IMPORT_ITEMS = 10_000
        private const val MAX_FILE_BYTES = 40L * 1024 * 1024 * 1024
        private const val MAX_ERROR_DETAILS = 20
        private const val COPY_BUFFER_BYTES = 64 * 1024
        private const val FREE_SPACE_HEADROOM_BYTES = 64L * 1024 * 1024
        private val IGNORED_NAMES = setOf(
            ".DS_Store",
            "Thumbs.db",
            "desktop.ini",
            ".git",
            "node_modules",
            "__pycache__",
        )
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val stagingGeneration = AtomicLong(0L)
    private var pendingPickResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickFolder" -> handlePickFolder(result)
                    "scanFolder" -> {
                        val uriStr = call.argument<String>("uri")
                        if (uriStr.isNullOrBlank()) {
                            result.error("bad_args", "Folder URI is required", null)
                        } else {
                            handleScanFolder(uriStr, result)
                        }
                    }
                    "stageFolder" -> {
                        val uriStr = call.argument<String>("uri")
                        val name = call.argument<String>("name") ?: ""
                        val expectedBytes = (call.argument<Number>("expectedBytes"))?.toLong() ?: 0L
                        if (uriStr.isNullOrBlank()) {
                            result.error("bad_args", "Folder URI is required", null)
                        } else {
                            handleStageFolder(uriStr, name, expectedBytes, result)
                        }
                    }
                    "cancelStaging" -> {
                        stagingGeneration.incrementAndGet()
                        result.success(null)
                    }
                    "clearStagedFolders" -> {
                        ioExecutor.execute {
                            File(cacheDir, STAGE_DIR_NAME).deleteRecursively()
                            mainHandler.post { result.success(null) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun handlePickFolder(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "Folder picker is already open", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        @Suppress("DEPRECATION")
        startActivityForResult(intent, REQ_OPEN_TREE)
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_OPEN_TREE) {
            val pending = pendingPickResult
            pendingPickResult = null
            if (pending == null) return
            val treeUri = data?.data
            if (resultCode != Activity.RESULT_OK || treeUri == null) {
                pending.success(null)
                return
            }
            val name = queryTreeDisplayName(treeUri)
            pending.success(mapOf("uri" to treeUri.toString(), "name" to name))
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun handleScanFolder(uriStr: String, result: MethodChannel.Result) {
        ioExecutor.execute {
            try {
                val treeUri = Uri.parse(uriStr)
                val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
                val folderName = queryTreeDisplayName(treeUri)

                var files = 0
                var folders = 0
                var totalBytes = 0L
                var oversize = 0
                var empty = 0
                var ignored = 0
                var limitExceeded = false
                var errorCount = 0
                val errors = mutableListOf<String>()

                fun addError(label: String, msg: String) {
                    errorCount++
                    if (errors.size < MAX_ERROR_DETAILS) {
                        errors.add("$label: $msg")
                    }
                }

                fun walk(parentDocId: String, parentLabel: String) {
                    if (limitExceeded) return
                    val childrenUri =
                        DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
                    val projection = arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                        DocumentsContract.Document.COLUMN_SIZE,
                        DocumentsContract.Document.COLUMN_FLAGS,
                    )
                    try {
                        contentResolver.query(childrenUri, projection, null, null, null)?.use { c ->
                            val idCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                            val nameCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                            val mimeCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                            val sizeCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                            val flagsCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)

                            while (c.moveToNext()) {
                                if (limitExceeded) break
                                val docId = if (idCol >= 0) c.getString(idCol) else null
                                val name = if (nameCol >= 0) c.getString(nameCol) else null
                                val mime = if (mimeCol >= 0) c.getString(mimeCol) else ""
                                val sizeKnown = sizeCol >= 0 && !c.isNull(sizeCol)
                                val size = if (sizeKnown) c.getLong(sizeCol) else -1L
                                val flags = if (flagsCol >= 0 && !c.isNull(flagsCol)) c.getInt(flagsCol) else 0

                                if (docId.isNullOrEmpty() || name.isNullOrEmpty()) continue
                                val isVirtual = (flags and DocumentsContract.Document.FLAG_VIRTUAL_DOCUMENT) != 0
                                if (isVirtual || IGNORED_NAMES.contains(name)) {
                                    ignored++
                                    continue
                                }

                                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                                    folders++
                                    if (files + folders > MAX_IMPORT_ITEMS) {
                                        limitExceeded = true
                                        break
                                    }
                                    walk(docId, name)
                                } else {
                                    if (sizeKnown && size == 0L) {
                                        empty++
                                        continue
                                    }
                                    if (sizeKnown && size > MAX_FILE_BYTES) {
                                        oversize++
                                        continue
                                    }
                                    files++
                                    if (sizeKnown && size > 0L) {
                                        totalBytes += size
                                    }
                                    if (files + folders > MAX_IMPORT_ITEMS) {
                                        limitExceeded = true
                                        break
                                    }
                                }
                            }
                        } ?: addError(parentLabel, "could not list folder")
                    } catch (e: Exception) {
                        addError(parentLabel, e.message ?: "could not read folder")
                    }
                }

                walk(rootDocId, folderName)

                val payload = mapOf(
                    "name" to folderName,
                    "files" to files,
                    "folders" to folders,
                    "bytes" to totalBytes,
                    "oversize" to oversize,
                    "empty" to empty,
                    "ignored" to ignored,
                    "limit_exceeded" to limitExceeded,
                    "error_count" to errorCount,
                    "errors" to errors,
                )
                mainHandler.post { result.success(payload) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("scan_failed", e.message ?: "Could not scan folder", null)
                }
            }
        }
    }

    private fun handleStageFolder(
        uriStr: String,
        requestedName: String,
        expectedBytes: Long,
        result: MethodChannel.Result,
    ) {
        val myGen = stagingGeneration.incrementAndGet()
        ioExecutor.execute {
            val stageBase = File(cacheDir, STAGE_DIR_NAME)
            stageBase.deleteRecursively()
            val runDir = File(stageBase, System.currentTimeMillis().toString())
            try {
                if (stagingGeneration.get() != myGen) throw CancelledException()
                if (expectedBytes > 0L) {
                    val stat = StatFs(cacheDir.absolutePath)
                    if (stat.availableBytes < expectedBytes + FREE_SPACE_HEADROOM_BYTES) {
                        mainHandler.post {
                            result.error(
                                "insufficient_space",
                                "Not enough free storage on your phone to prepare this folder",
                                null,
                            )
                        }
                        return@execute
                    }
                }

                val treeUri = Uri.parse(uriStr)
                val rootDocId = DocumentsContract.getTreeDocumentId(treeUri)
                val folderName = sanitizeName(
                    requestedName.ifBlank { queryTreeDisplayName(treeUri) },
                    fallback = "Folder",
                )
                val stagedRoot = File(runDir, folderName)
                if (!stagedRoot.mkdirs() && !stagedRoot.isDirectory) {
                    throw IllegalStateException("Could not create temporary staging folder")
                }

                val buffer = ByteArray(COPY_BUFFER_BYTES)

                fun copyTree(parentDocId: String, destDir: File) {
                    if (stagingGeneration.get() != myGen) throw CancelledException()
                    val childrenUri =
                        DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
                    val projection = arrayOf(
                        DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                        DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                        DocumentsContract.Document.COLUMN_MIME_TYPE,
                        DocumentsContract.Document.COLUMN_SIZE,
                        DocumentsContract.Document.COLUMN_FLAGS,
                    )
                    contentResolver.query(childrenUri, projection, null, null, null)?.use { c ->
                        val idCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
                        val nameCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
                        val mimeCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
                        val sizeCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
                        val flagsCol = c.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)

                        while (c.moveToNext()) {
                            if (stagingGeneration.get() != myGen) throw CancelledException()
                            val docId = if (idCol >= 0) c.getString(idCol) else null
                            val rawName = if (nameCol >= 0) c.getString(nameCol) else null
                            val mime = if (mimeCol >= 0) c.getString(mimeCol) else ""
                            val sizeKnown = sizeCol >= 0 && !c.isNull(sizeCol)
                            val size = if (sizeKnown) c.getLong(sizeCol) else -1L
                            val flags = if (flagsCol >= 0 && !c.isNull(flagsCol)) c.getInt(flagsCol) else 0

                            if (docId.isNullOrEmpty() || rawName.isNullOrEmpty()) continue
                            val isVirtual = (flags and DocumentsContract.Document.FLAG_VIRTUAL_DOCUMENT) != 0
                            if (isVirtual || IGNORED_NAMES.contains(rawName)) continue

                            val safeName = sanitizeName(rawName, fallback = "item")
                            val target = uniqueChild(destDir, safeName)
                            if (!target.canonicalPath.startsWith(destDir.canonicalPath + File.separator)) {
                                continue
                            }

                            if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                                target.mkdirs()
                                copyTree(docId, target)
                            } else {
                                if (sizeKnown && (size == 0L || size > MAX_FILE_BYTES)) continue
                                val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
                                var written = 0L
                                contentResolver.openInputStream(docUri)?.use { input ->
                                    FileOutputStream(target).use { output ->
                                        while (true) {
                                            if (stagingGeneration.get() != myGen) throw CancelledException()
                                            val n = input.read(buffer)
                                            if (n <= 0) break
                                            output.write(buffer, 0, n)
                                            written += n
                                        }
                                    }
                                }
                                if (written == 0L && target.exists()) {
                                    target.delete()
                                }
                            }
                        }
                    }
                }

                copyTree(rootDocId, stagedRoot)
                if (stagingGeneration.get() != myGen) throw CancelledException()
                mainHandler.post { result.success(stagedRoot.absolutePath) }
            } catch (_: CancelledException) {
                runDir.deleteRecursively()
                mainHandler.post {
                    result.error("cancelled", "Upload cancelled", null)
                }
            } catch (e: Exception) {
                runDir.deleteRecursively()
                mainHandler.post {
                    result.error(
                        "stage_failed",
                        e.message ?: "Could not prepare folder for upload",
                        null,
                    )
                }
            }
        }
    }

    private fun queryTreeDisplayName(treeUri: Uri): String {
        val docId = DocumentsContract.getTreeDocumentId(treeUri)
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        try {
            contentResolver.query(
                docUri,
                arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) {
                    val name = c.getString(0)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {}
        val tail = docId.substringAfterLast(':').substringAfterLast('/')
        return tail.ifBlank { "Folder" }
    }

    private fun sanitizeName(raw: String, fallback: String): String {
        val cleaned = raw.replace('/', '_').replace('\\', '_').trim()
        if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") return fallback
        return cleaned
    }

    private fun uniqueChild(dir: File, name: String): File {
        var candidate = File(dir, name)
        if (!candidate.exists()) return candidate
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 2
        while (candidate.exists()) {
            candidate = File(dir, "$stem ($i)$ext")
            i++
        }
        return candidate
    }

    override fun onDestroy() {
        stagingGeneration.incrementAndGet()
        ioExecutor.shutdownNow()
        super.onDestroy()
    }

    private class CancelledException : Exception()
}
