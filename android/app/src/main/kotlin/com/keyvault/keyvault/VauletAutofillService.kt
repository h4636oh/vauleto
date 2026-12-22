package com.keyvault.keyvault

import android.app.PendingIntent
import android.app.assist.AssistStructure
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.os.CancellationSignal
import android.service.autofill.AutofillService
import android.service.autofill.Dataset
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.FillResponse
import android.service.autofill.InlinePresentation
import android.service.autofill.SaveCallback
import android.service.autofill.SaveRequest
import android.view.View
import android.view.autofill.AutofillId
import android.widget.RemoteViews
import android.widget.inline.InlinePresentationSpec
import androidx.annotation.RequiresApi
import androidx.autofill.inline.UiVersions
import androidx.autofill.inline.v1.InlineSuggestionUi
import org.json.JSONArray
import java.util.regex.Pattern

/**
 * Offers Vaulet document fields (ID numbers, account numbers, addresses…) as
 * autofill suggestions. On Android 11+ these show up as chips inside Gboard's
 * suggestion strip. Only field *labels* are shown; the value is released after
 * biometric / device-credential confirmation in [AutofillAuthActivity].
 */
@RequiresApi(Build.VERSION_CODES.O)
class VauletAutofillService : AutofillService() {

    override fun onFillRequest(
        request: FillRequest,
        cancellationSignal: CancellationSignal,
        callback: FillCallback,
    ) {
        try {
            callback.onSuccess(buildResponse(request))
        } catch (e: Exception) {
            callback.onSuccess(null)
        }
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        callback.onSuccess()
    }

    private fun buildResponse(request: FillRequest): FillResponse? {
        val structure = request.fillContexts.lastOrNull()?.structure ?: return null
        if (structure.activityComponent?.packageName == packageName) return null

        val target = findTargetField(structure) ?: return null
        val items = AutofillItems.load(this)
        if (items.isEmpty()) return null

        val ranked = AutofillItems.rank(items, target.context)
        val inlineRequest = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            request.inlineSuggestionsRequest
        } else {
            null
        }

        val response = FillResponse.Builder()
        var requestCode = 0

        // Inline (Gboard) has a hard cap; keep one slot for "Search Vaulet".
        val maxInline = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && inlineRequest != null) {
            (inlineRequest.maxSuggestionCount - 1).coerceAtLeast(0)
        } else {
            0
        }
        val maxDropdown = 12
        val shown = ranked.take(maxOf(maxInline, maxDropdown))

        shown.forEachIndexed { index, item ->
            val auth = AutofillAuthActivity.itemIntent(this, target.id, item)
            val sender = pendingSender(auth, requestCode++)
            val builder = Dataset.Builder()
            val presentation = dropdownView(item.label)
            val filter = AutofillItems.labelFilter(item.label)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && inlineRequest != null && index < maxInline) {
                val inline = inlinePresentation(
                    inlineRequest.inlinePresentationSpecs,
                    index,
                    title = AutofillItems.shortLabel(item.label),
                    subtitle = item.documentTitle,
                    pinned = false,
                )
                if (inline != null) {
                    builder.setValue(target.id, null, filter, presentation, inline)
                } else {
                    builder.setValue(target.id, null, filter, presentation)
                }
            } else {
                builder.setValue(target.id, null, filter, presentation)
            }
            builder.setAuthentication(sender)
            response.addDataset(builder.build())
        }

        // Always-available entry that opens a searchable picker.
        val searchSender = pendingSender(AutofillAuthActivity.searchIntent(this, target.id), requestCode)
        val searchBuilder = Dataset.Builder()
        val searchView = dropdownView("Search Vaulet…")
        val matchAll = Pattern.compile("(?s).*")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && inlineRequest != null) {
            val inline = inlinePresentation(
                inlineRequest.inlinePresentationSpecs,
                shown.size.coerceAtMost(maxInline),
                title = "Vaulet",
                subtitle = null,
                pinned = true,
            )
            if (inline != null) {
                searchBuilder.setValue(target.id, null, matchAll, searchView, inline)
            } else {
                searchBuilder.setValue(target.id, null, matchAll, searchView)
            }
        } else {
            searchBuilder.setValue(target.id, null, matchAll, searchView)
        }
        searchBuilder.setAuthentication(searchSender)
        response.addDataset(searchBuilder.build())

        return response.build()
    }

    private fun pendingSender(intent: Intent, requestCode: Int) =
        PendingIntent.getActivity(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        ).intentSender

    private fun dropdownView(text: String) =
        RemoteViews(packageName, android.R.layout.simple_list_item_1).apply {
            setTextViewText(android.R.id.text1, text)
        }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun inlinePresentation(
        specs: List<InlinePresentationSpec>,
        index: Int,
        title: String,
        subtitle: String?,
        pinned: Boolean,
    ): InlinePresentation? {
        if (specs.isEmpty()) return null
        val spec = specs[index.coerceAtMost(specs.size - 1)]
        val style = spec.style
        if (!UiVersions.getVersions(style).contains(UiVersions.INLINE_UI_VERSION_1)) return null

        val attribution = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val content = InlineSuggestionUi.newContentBuilder(attribution)
            .setTitle(title)
            .setStartIcon(Icon.createWithResource(this, R.drawable.ic_vaulet_wallet))
            .setContentDescription("Vaulet: $title")
        if (!subtitle.isNullOrBlank() && !pinned) content.setSubtitle(subtitle)
        return InlinePresentation(content.build().slice, spec, pinned)
    }

    private data class TargetField(val id: AutofillId, val context: String)

    /** The focused text field, plus whatever hints describe it. */
    private fun findTargetField(structure: AssistStructure): TargetField? {
        var focused: AssistStructure.ViewNode? = null
        var firstText: AssistStructure.ViewNode? = null

        fun walk(node: AssistStructure.ViewNode?) {
            if (node == null || focused != null) return
            if (node.autofillId != null && node.autofillType == View.AUTOFILL_TYPE_TEXT) {
                if (node.isFocused) {
                    focused = node
                    return
                }
                if (firstText == null) firstText = node
            }
            for (i in 0 until node.childCount) walk(node.getChildAt(i))
        }

        for (i in 0 until structure.windowNodeCount) {
            walk(structure.getWindowNodeAt(i).rootViewNode)
        }
        val node = focused ?: firstText ?: return null
        val id = node.autofillId ?: return null
        return TargetField(id, describe(node))
    }

    private fun describe(node: AssistStructure.ViewNode): String {
        val parts = mutableListOf<String>()
        node.autofillHints?.let { parts.addAll(it) }
        node.hint?.let { parts.add(it) }
        node.idEntry?.let { parts.add(it) }
        node.contentDescription?.let { parts.add(it.toString()) }
        node.htmlInfo?.attributes?.forEach { pair ->
            val key = pair.first?.lowercase()
            if (key == "name" || key == "id" || key == "placeholder" || key == "aria-label" || key == "autocomplete") {
                pair.second?.let { parts.add(it) }
            }
        }
        return parts.joinToString(" ")
    }
}

/** Shared helpers for the autofill service and its picker activity. */
object AutofillItems {
    data class Item(
        val label: String,
        val value: String,
        val entryId: String,
        val documentTitle: String,
    )

    fun load(context: Context): List<Item> {
        val list = mutableListOf<Item>()
        try {
            val array = JSONArray(KeyboardCredentialStore.loadCredentialsJson(context))
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val label = obj.optString("label", "")
                val value = obj.optString("value", "")
                if (label.isBlank() || value.isBlank()) continue
                // Long free-text notes are not useful as field suggestions.
                if (value.length > 200) continue
                list.add(
                    Item(
                        label = label,
                        value = value,
                        entryId = obj.optString("entryId", ""),
                        documentTitle = label.substringBefore(" > ").trim(),
                    )
                )
            }
        } catch (_: Exception) {
        }
        return list
    }

    fun find(context: Context, entryId: String, label: String): Item? =
        load(context).firstOrNull { it.entryId == entryId && it.label == label }

    fun shortLabel(label: String): String {
        val leaf = label.substringAfterLast(" > ").trim()
        return if (leaf.length <= 28) leaf else leaf.take(27) + "…"
    }

    private val synonyms = listOf(
        setOf("aadhaar", "aadhar", "uid", "uidai"),
        setOf("pan", "permanent"),
        setOf("passport"),
        setOf("licence", "license", "dl", "driving"),
        setOf("vehicle", "registration", "rc", "plate"),
        setOf("phone", "mobile", "tel", "contact"),
        setOf("email", "mail"),
        setOf("address", "street", "addr", "line1", "line2"),
        setOf("pin", "pincode", "zip", "postal", "postcode"),
        setOf("account", "acc", "acct", "iban"),
        setOf("ifsc", "routing", "swift", "bic"),
        setOf("dob", "birth", "birthday", "bday"),
        setOf("policy", "insurance"),
        setOf("gst", "gstin", "tax", "vat"),
        setOf("voter", "epic"),
        setOf("name", "fullname", "given", "family"),
    )

    private fun tokens(text: String): Set<String> =
        text.replace(Regex("([a-z])([A-Z])"), "$1 $2")
            .lowercase()
            .split(Regex("[^a-z0-9]+"))
            .filter { it.length >= 2 }
            .toSet()

    private fun expand(words: Set<String>): Set<String> {
        val out = words.toMutableSet()
        for (group in synonyms) {
            if (words.any { it in group }) out.addAll(group)
        }
        return out
    }

    /** Most relevant first; ties keep vault order. */
    fun rank(items: List<Item>, fieldContext: String): List<Item> {
        val fieldWords = expand(tokens(fieldContext))
        if (fieldWords.isEmpty()) return items
        return items
            .mapIndexed { index, item ->
                val labelWords = expand(tokens(item.label))
                val score = labelWords.count { lw ->
                    fieldWords.any { fw -> fw == lw || (fw.length >= 4 && lw.startsWith(fw)) || (lw.length >= 4 && fw.startsWith(lw)) }
                }
                Triple(item, score, index)
            }
            .sortedWith(compareByDescending<Triple<Item, Int, Int>> { it.second }.thenBy { it.third })
            .map { it.first }
    }

    /**
     * Regex matched by the framework against what the user has typed in the
     * field (lower-cased). Typing the start of any word of the label keeps the
     * suggestion visible, so users can narrow chips by typing "aad", "pass"…
     */
    fun labelFilter(label: String): Pattern {
        val words = label.lowercase().split(Regex("[^\\p{L}\\p{N}]+")).filter { it.isNotEmpty() }.distinct()
        if (words.isEmpty()) return Pattern.compile("(?s).*")
        val alternatives = words.joinToString("|") { prefixRegex(it) }
        return Pattern.compile("\\s*(?:$alternatives)\\s*", Pattern.DOTALL)
    }

    private fun prefixRegex(word: String): String {
        val sb = StringBuilder()
        word.forEachIndexed { i, c ->
            sb.append(Pattern.quote(c.toString()))
            if (i < word.length - 1) sb.append("(?:")
        }
        repeat(word.length - 1) { sb.append(")?") }
        return sb.toString()
    }
}
