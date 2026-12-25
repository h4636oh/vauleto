package com.h4636oh.vauleto

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/** Draws PDF pages to JPEG images with the platform's own PDF renderer. */
object PdfPages {
    /**
     * PdfRenderer (pdfium) is not safe to use from several threads at once,
     * so every render runs on this one background thread, in call order.
     */
    val executor: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "pdf-render").apply { isDaemon = true }
    }

    /** Pages [from] until [from] + [count] (clamped to the document). */
    class Result(val pageCount: Int, val pages: List<ByteArray>, val aspects: List<Double>)

    fun pageCount(cacheDir: File, pdf: ByteArray): Int =
        withRenderer(cacheDir, pdf) { it.pageCount }

    fun render(cacheDir: File, pdf: ByteArray, width: Int, from: Int, count: Int): Result =
        withRenderer(cacheDir, pdf) { renderer ->
            val total = renderer.pageCount
            val start = from.coerceIn(0, total)
            val end = (start.toLong() + count.coerceAtLeast(0)).coerceAtMost(total.toLong()).toInt()
            val pages = mutableListOf<ByteArray>()
            val aspects = mutableListOf<Double>()
            for (i in start until end) {
                renderer.openPage(i).use { page ->
                    val w = width.coerceIn(64, 2048)
                    val h = (w.toFloat() * page.height / page.width).toInt().coerceIn(1, 4096)
                    val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                    try {
                        bitmap.eraseColor(Color.WHITE) // PDFs assume a white sheet
                        page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        val stream = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.JPEG, 85, stream)
                        pages.add(stream.toByteArray())
                        aspects.add(w.toDouble() / h)
                    } finally {
                        bitmap.recycle()
                    }
                }
            }
            Result(total, pages, aspects)
        }

    /**
     * Opens [pdf] for PdfRenderer, which needs a seekable descriptor. On
     * Android 11+ the bytes go to an anonymous in-memory file (memfd), so the
     * decrypted document never touches storage; older versions use a temp
     * file in [cacheDir] that is deleted before this returns.
     */
    private fun <T> withRenderer(cacheDir: File, pdf: ByteArray, block: (PdfRenderer) -> T): T {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val fd = memoryDescriptor(pdf)
            if (fd != null) {
                return fd.use { pfd -> PdfRenderer(pfd).use(block) }
            }
        }
        val file = File.createTempFile("render", ".pdf", cacheDir)
        try {
            file.writeBytes(pdf)
            return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                PdfRenderer(pfd).use(block)
            }
        } finally {
            file.delete()
        }
    }

    /** A memfd holding [pdf], rewound to the start; null if unavailable. */
    private fun memoryDescriptor(pdf: ByteArray): ParcelFileDescriptor? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return null
        val fd = try {
            Os.memfd_create("vauleto-pdf", OsConstants.MFD_CLOEXEC)
        } catch (e: Exception) {
            return null
        }
        try {
            var off = 0
            while (off < pdf.size) {
                off += Os.write(fd, pdf, off, pdf.size - off)
            }
            Os.lseek(fd, 0, OsConstants.SEEK_SET)
            return ParcelFileDescriptor.dup(fd)
        } catch (e: Exception) {
            return null
        } finally {
            try {
                Os.close(fd)
            } catch (_: Exception) {
            }
        }
    }
}
