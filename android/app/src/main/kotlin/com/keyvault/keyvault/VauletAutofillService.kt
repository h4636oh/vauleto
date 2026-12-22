package com.keyvault.keyvault

import android.app.assist.AssistStructure
import android.os.CancellationSignal
import android.service.autofill.AutofillService
import android.service.autofill.Dataset
import android.service.autofill.FillCallback
import android.service.autofill.FillRequest
import android.service.autofill.FillResponse
import android.service.autofill.SaveCallback
import android.service.autofill.SaveRequest
import android.view.View
import android.view.autofill.AutofillId
import android.view.autofill.AutofillValue
import android.widget.RemoteViews
import org.json.JSONArray

/**
 * Basic AutofillService: when the vault session is unlocked, offers pinned
 * SecurePinStore values as datasets for username / password / text fields.
 */
class VauletAutofillService : AutofillService() {

    override fun onFillRequest(
        request: FillRequest,
        cancellationSignal: CancellationSignal,
        callback: FillCallback,
    ) {
        if (!SecurePinStore.isSessionUnlocked(this)) {
            callback.onSuccess(null)
            return
        }

        val pins = loadPinnedItems()
        if (pins.isEmpty()) {
            callback.onSuccess(null)
            return
        }

        val structure = request.fillContexts.lastOrNull()?.structure
        if (structure == null) {
            callback.onSuccess(null)
            return
        }

        val fieldIds = mutableListOf<AutofillId>()
        collectAutofillIds(structure, fieldIds)
        if (fieldIds.isEmpty()) {
            callback.onSuccess(null)
            return
        }

        val responseBuilder = FillResponse.Builder()
        for (pin in pins) {
            val presentation = RemoteViews(packageName, android.R.layout.simple_list_item_1).apply {
                setTextViewText(android.R.id.text1, pin.label)
            }
            val datasetBuilder = Dataset.Builder(presentation)
            for (id in fieldIds) {
                datasetBuilder.setValue(id, AutofillValue.forText(pin.value))
            }
            responseBuilder.addDataset(datasetBuilder.build())
        }

        try {
            callback.onSuccess(responseBuilder.build())
        } catch (e: Exception) {
            callback.onFailure(e.message)
        }
    }

    override fun onSaveRequest(request: SaveRequest, callback: SaveCallback) {
        // Read-only autofill — no save support.
        callback.onSuccess()
    }

    private data class PinnedFill(val label: String, val value: String)

    private fun loadPinnedItems(): List<PinnedFill> {
        val list = mutableListOf<PinnedFill>()
        try {
            val array = JSONArray(SecurePinStore.loadPinsJson(this))
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val label = obj.optString("label", "Vaulet Secret")
                val value = obj.optString("value", "")
                if (value.isNotEmpty()) {
                    list.add(PinnedFill(label, value))
                }
            }
        } catch (_: Exception) {
            // ignore
        }
        return list
    }

    private fun collectAutofillIds(
        structure: AssistStructure,
        out: MutableList<AutofillId>,
    ) {
        for (i in 0 until structure.windowNodeCount) {
            walkNode(structure.getWindowNodeAt(i).rootViewNode, out)
        }
    }

    private fun walkNode(node: AssistStructure.ViewNode?, out: MutableList<AutofillId>) {
        if (node == null) return
        val id = node.autofillId
        if (id != null && isFillable(node)) {
            out.add(id)
        }
        for (i in 0 until node.childCount) {
            walkNode(node.getChildAt(i), out)
        }
    }

    private fun isFillable(node: AssistStructure.ViewNode): Boolean {
        if (node.autofillId == null) return false

        val hints = node.autofillHints
        if (!hints.isNullOrEmpty()) {
            for (hint in hints) {
                val h = hint.lowercase()
                if (h.contains("username") || h.contains("email") ||
                    h.contains("password") || h.contains("name") ||
                    h.contains("phone") || h.contains("otp") ||
                    h.contains("credit") || h == "text"
                ) {
                    return true
                }
            }
        }

        if (node.autofillType == View.AUTOFILL_TYPE_TEXT) return true
        return node.className?.contains("EditText", ignoreCase = true) == true
    }
}
