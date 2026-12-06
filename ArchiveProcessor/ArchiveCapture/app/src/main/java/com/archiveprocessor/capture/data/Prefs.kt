package com.archiveprocessor.capture.data

import android.content.Context
import com.archiveprocessor.capture.net.MacEndpoint
import com.archiveprocessor.capture.net.PhoneQueueStatus
import java.util.UUID

/** Lightweight persistence: the paired Mac endpoint + recently used years (for quick date chips). */
class Prefs(context: Context) {
    private val sp = context.getSharedPreferences("archivecapture", Context.MODE_PRIVATE)

    private companion object {
        val statusWriteLock = Any()
    }

    // Called by the off-main status writer. A report can create a durable hold on the Mac, so
    // the phone must be able to identify itself and advance its revision after a process death.
    fun nextPhoneStatus(pending: Int): PhoneQueueStatus? = synchronized(statusWriteLock) {
        val sender = sp.getString("statusSender", null) ?: UUID.randomUUID().toString()
        val revision = maxOf(System.currentTimeMillis(), sp.getLong("statusRevision", 0) + 1)
        val saved = sp.edit().putString("statusSender", sender).putLong("statusRevision", revision).commit()
        if (saved) PhoneQueueStatus(sender, revision, pending) else null
    }

    fun saveEndpoint(e: MacEndpoint) {
        sp.edit().putString("host", e.host).putInt("port", e.port)
            .putString("token", e.token).putString("name", e.name)
            .putString("mode", e.mode).putString("account", e.account).apply()
    }

    fun loadEndpoint(): MacEndpoint? {
        val token = sp.getString("token", null) ?: return null
        val name = sp.getString("name", "Mac") ?: "Mac"
        val mode = sp.getString("mode", "lan") ?: "lan"
        if (mode == "aoa") return MacEndpoint("", 0, token, name, "aoa")
        if (mode == "cloud") return MacEndpoint("", 0, token, name, "cloud", sp.getString("account", null))
        val host = sp.getString("host", null) ?: return null
        val port = sp.getInt("port", 0)
        if (port <= 0) return null
        return MacEndpoint(host, port, token, name, "lan")
    }

    fun clearEndpoint() {
        sp.edit().remove("host").remove("port").remove("token").remove("name")
            .remove("mode").remove("account").apply()
    }

    /** Recent years, most-recent first (max 5). Months are intentionally NOT tracked (no recency bias). */
    fun recentYears(): List<Int> =
        (sp.getString("recentYears", "") ?: "").split(",").mapNotNull { it.toIntOrNull() }

    fun noteYear(year: Int) {
        val list = (listOf(year) + recentYears()).distinct().take(5)
        sp.edit().putString("recentYears", list.joinToString(",")).apply()
    }
}
