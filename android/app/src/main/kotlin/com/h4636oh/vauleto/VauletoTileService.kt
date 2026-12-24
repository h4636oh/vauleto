package com.h4636oh.vauleto

import android.app.AlertDialog
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.widget.Toast
import org.json.JSONArray

data class PinnedItem(val label: String, val value: String, val entryId: String? = null)

class VauletoTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        updateTileState()
    }

    override fun onClick() {
        super.onClick()
        if (!SecurePinStore.isSessionUnlocked(this)) {
            Toast.makeText(this, "Unlock Vauleto first", Toast.LENGTH_SHORT).show()
            return
        }

        val items = getPinnedItems()
        if (items.isEmpty()) {
            Toast.makeText(this, "No credential pinned to Quick Tile", Toast.LENGTH_SHORT).show()
            return
        }

        val runAction = {
            handleTileAction(items)
        }

        if (isLocked) {
            unlockAndRun {
                requestAuthThen(items.firstOrNull()?.label ?: "secret", runAction)
            }
        } else {
            requestAuthThen(items.firstOrNull()?.label ?: "secret", runAction)
        }
    }

    private fun requestAuthThen(label: String, action: () -> Unit) {
        PinAuthActivity.pendingAction = action
        val intent = Intent(this, PinAuthActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            putExtra(PinAuthActivity.EXTRA_LABEL, label)
        }
        // Collapse QS panel then launch auth
        startActivityAndCollapse(intent)
    }

    private fun handleTileAction(items: List<PinnedItem>) {
        if (items.size == 1) {
            showActionDialog(items[0])
        } else {
            showSelectionDialog(items)
        }
    }

    private fun showSelectionDialog(items: List<PinnedItem>) {
        try {
            val labels = items.map { it.label }.toTypedArray()

            val builder = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Select Credential")
                .setItems(labels) { dialog, which ->
                    val selected = items[which]
                    dialog.dismiss()
                    showActionDialog(selected)
                }
                .setNegativeButton("Cancel") { dialog, _ ->
                    dialog.dismiss()
                }

            val dialog = builder.create()
            showDialog(dialog)
        } catch (e: Exception) {
            if (items.isNotEmpty()) {
                showActionDialog(items[0])
            }
        }
    }

    private fun showActionDialog(item: PinnedItem) {
        try {
            val actions = arrayOf("Copy", "Open in Vauleto")
            val builder = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle(item.label)
                .setItems(actions) { dialog, which ->
                    when (which) {
                        0 -> copyToClipboard(item.label, item.value)
                        1 -> openInVauleto(item)
                    }
                    dialog.dismiss()
                }
                .setNegativeButton("Cancel") { dialog, _ ->
                    dialog.dismiss()
                }

            val dialog = builder.create()
            showDialog(dialog)
        } catch (e: Exception) {
            copyToClipboard(item.label, item.value)
        }
    }

    private fun openInVauleto(item: PinnedItem) {
        try {
            val intent = Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(MainActivity.EXTRA_VAULETO_ACTION, MainActivity.ACTION_OPEN)
                val entryId = item.entryId
                if (!entryId.isNullOrEmpty()) {
                    putExtra(MainActivity.EXTRA_ENTRY_ID, entryId)
                }
            }
            startActivity(intent)
        } catch (e: Exception) {
            Toast.makeText(this, "Could not open Vauleto: ${e.message}", Toast.LENGTH_SHORT).show()
        }
    }

    private fun updateTileState() {
        val tile = qsTile ?: return
        val sessionOk = SecurePinStore.isSessionUnlocked(this)
        val items = if (sessionOk) getPinnedItems() else emptyList()

        if (!sessionOk) {
            tile.state = Tile.STATE_INACTIVE
            tile.label = "Vauleto Locked"
            tile.subtitle = "Unlock app first"
        } else if (items.isEmpty()) {
            tile.state = Tile.STATE_INACTIVE
            tile.label = "Vauleto (No Pin)"
            tile.subtitle = "Tap to setup"
        } else if (items.size == 1) {
            tile.state = Tile.STATE_ACTIVE
            tile.label = items[0].label
            tile.subtitle = "Tap for actions"
        } else {
            tile.state = Tile.STATE_ACTIVE
            tile.label = "Vauleto (${items.size} Pinned)"
            tile.subtitle = "Tap to choose"
        }
        tile.updateTile()
    }

    private fun getPinnedItems(): List<PinnedItem> {
        val list = mutableListOf<PinnedItem>()
        try {
            val array = JSONArray(SecurePinStore.loadPinsJson(this))
            for (i in 0 until array.length()) {
                val obj = array.getJSONObject(i)
                val label = obj.optString("label", "Vauleto Secret")
                val value = obj.optString("value", "")
                val entryId = obj.optString("entryId", "").ifEmpty { null }
                if (value.isNotEmpty()) {
                    list.add(PinnedItem(label, value, entryId))
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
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

            Handler(Looper.getMainLooper()).postDelayed({
                try {
                    val current = clipboard.primaryClip
                    val stillOurs = current != null &&
                        current.itemCount > 0 &&
                        current.getItemAt(0).coerceToText(this).toString() == value
                    if (stillOurs) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            clipboard.clearPrimaryClip()
                        } else {
                            clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
                        }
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
