package com.h4636oh.vauleto

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.ByteArrayOutputStream
import java.io.File

/** Draws PDF pages to JPEG images with the platform's own PDF renderer. */
object PdfPages {
    fun render(cacheDir: File, pdf: ByteArray, width: Int, maxPages: Int): List<ByteArray> {
        // PdfRenderer needs a seekable file; the copy is removed straight after.
        val file = File.createTempFile("render", ".pdf", cacheDir)
        try {
            file.writeBytes(pdf)
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                PdfRenderer(fd).use { renderer ->
                    val out = mutableListOf<ByteArray>()
                    for (i in 0 until minOf(renderer.pageCount, maxPages)) {
                        renderer.openPage(i).use { page ->
                            val w = width.coerceIn(64, 2048)
                            val h = (w.toFloat() * page.height / page.width).toInt().coerceIn(1, 4096)
                            val bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                            bitmap.eraseColor(Color.WHITE) // PDFs assume a white sheet
                            page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                            val stream = ByteArrayOutputStream()
                            bitmap.compress(Bitmap.CompressFormat.JPEG, 85, stream)
                            bitmap.recycle()
                            out.add(stream.toByteArray())
                        }
                    }
                    return out
                }
            }
        } finally {
            file.delete()
        }
    }
}
