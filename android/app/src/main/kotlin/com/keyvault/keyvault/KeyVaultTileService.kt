package com.keyvault.keyvault

import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject

data class PinnedItem(val label: String, val value: String)

class KeyVaultTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        updateTileState()
    }

    override fun onClick() {
        super.onClick()
        val items = getPinnedItems()

        if (items.isEmpty()) {
            Toast.makeText(this, "No credential pinned to Quick Tile", Toast.LENGTH_SHORT).show()
            return
        }

        if (isLocked) {
            unlockAndRun {
                handleTileAction(items)
            }
        } else {
            handleTileAction(items)
        }
    }

    private fun handleTileAction(items: List<PinnedItem>) {
        if (items.size == 1) {
            copyToClipboard(items[0].label, items[0].value)
        } else {
            showSelectionDialog(items)
        }
    }

    private fun showSelectionDialog(items: List<PinnedItem>) {
        try {
            val labels = items.map { it.label }.toTypedArray()

            val builder = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Select Credential to Copy")
                .setItems(labels) { dialog, which ->
                    val selected = items[which]
                    copyToClipboard(selected.label, selected.value)
                    dialog.dismiss()
                }
                .setNegativeButton("Cancel") { dialog, _ ->
                    dialog.dismiss()
                }

            val dialog = builder.create()
            showDialog(dialog)
        } catch (e: Exception) {
            // Fallback: if showing dialog fails for any reason, copy the first item
            if (items.isNotEmpty()) {
                copyToClipboard(items[0].label, items[0].value)
            }
        }
    }

    private fun updateTileState() {
        val tile = qsTile ?: return
        val items = getPinnedItems()

        if (items.isEmpty()) {
            tile.state = Tile.STATE_INACTIVE
            tile.label = "Vaulet (No Pin)"
            tile.subtitle = "Tap to setup"
        } else if (items.size == 1) {
            tile.state = Tile.STATE_ACTIVE
            tile.label = items[0].label
            tile.subtitle = "Tap to copy"
        } else {
            tile.state = Tile.STATE_ACTIVE
            tile.label = "Vaulet (${items.size} Pinned)"
            tile.subtitle = "Tap to choose & copy"
        }
        tile.updateTile()
    }

    private fun getPinnedItems(): List<PinnedItem> {
        val prefs = getSharedPreferences("KeyVaultPrefs", Context.MODE_PRIVATE)
        val targetsJsonStr = prefs.getString("pinned_targets_json", null)
        val list = mutableListOf<PinnedItem>()

        if (!targetsJsonStr.isNullOrEmpty()) {
            try {
                val array = JSONArray(targetsJsonStr)
                for (i in 0 until array.length()) {
                    val obj = array.getJSONObject(i)
                    val label = obj.optString("label", "Vaulet Secret")
                    val value = obj.optString("value", "")
                    if (value.isNotEmpty()) {
                        list.add(PinnedItem(label, value))
                    }
                }
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }

        // Fallback for single legacy target if array is empty
        if (list.isEmpty()) {
            val legacyJsonStr = prefs.getString("pinned_target_json", null)
            if (!legacyJsonStr.isNullOrEmpty()) {
                try {
                    val json = JSONObject(legacyJsonStr)
                    val label = json.optString("label", "Vaulet Secret")
                    val value = json.optString("value", "")
                    if (value.isNotEmpty()) {
                        list.add(PinnedItem(label, value))
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }
        }

        return list
    }

    private fun copyToClipboard(label: String, value: String) {
        if (value.isEmpty()) {
            Toast.makeText(this, "Pinned value is empty", Toast.LENGTH_SHORT).show()
            return
        }

        try {
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            val clip = ClipData.newPlainText(label, value)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                clip.description.extras = PersistableBundle().apply {
                    putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
                }
            }

            clipboard.setPrimaryClip(clip)
            Toast.makeText(this, "Copied \"$label\"! (Auto-clears in 30s)", Toast.LENGTH_SHORT).show()

            // Auto-clear clipboard after 30 seconds
            Handler(Looper.getMainLooper()).postDelayed({
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                        clipboard.clearPrimaryClip()
                    } else {
                        clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }, 30000L)

        } catch (e: Exception) {
            Toast.makeText(this, "Failed to copy pinned item: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }
}
