// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.manage

import com.ari1008.tribune.R
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.EmbyClient
import com.ari1008.tribune.data.EmbyJson
import com.ari1008.tribune.data.ServerError
import com.ari1008.tribune.data.ServerKind
import java.text.Collator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.put

/** A user of the server, as its administrator sees them. */
@Serializable
data class ServerUser(
    val id: String, val name: String = "", val lastActivityDate: String? = null,
    /** Sent back whole: the server takes a missing setting for its default. */ val policy: JsonObject = JsonObject(emptyMap()),
) {
    /** What an administrator can turn on or off for someone. */
    enum class Permission(val key: String, val title: Int, val about: Int) {
        LIVE("EnableLiveTvAccess", R.string.manage_live, R.string.manage_live_about),
        DOWNLOADS("EnableContentDownloading", R.string.manage_downloads, R.string.manage_downloads_about),
        AWAY("EnableRemoteAccess", R.string.manage_away, R.string.manage_away_about),
    }

    private fun flag(key: String) = (policy[key] as? JsonPrimitive)?.booleanOrNull
    val isAdministrator get() = flag("IsAdministrator") == true
    val isDisabled get() = flag(DISABLED) == true
    fun allows(permission: Permission) = flag(permission.key) != false
    /** Screens at once; null for no limit, which Emby writes 0. */
    val streams: Int? get() = (policy[STREAMS] as? JsonPrimitive)?.intOrNull?.takeIf { it > 0 }

    companion object {
        const val DISABLED = "IsDisabled"
        const val STREAMS = "SimultaneousStreamLimit"
        /** The limits to choose from, with the one in place when it is another. */
        fun limits(current: Int?): List<Int> = (listOfNotNull(current) + (1..5)).distinct().sorted()
    }
}

/** Something playing on the server now. */
data class Watching(val id: String, val user: String, val device: String, val title: String, /** 0 to 1. */ val progress: Float?, val isPaused: Boolean)

/** An Emby or Jellyfin server, for the users allowed to run it. */
class ServerAdmin(val account: Account, private val client: EmbyClient) {
    private val isJellyfin = account.kind == ServerKind.JELLYFIN
    /** Jellyfin counts signed-in devices instead, which is another thing. */
    val limitsStreams = !isJellyfin

    suspend fun isAllowed(): Boolean = client.get<ServerUser>("Users/${account.userId}").isAdministrator

    suspend fun users(): List<ServerUser> {
        val names = Collator.getInstance()
        return (if (isJellyfin) client.get<List<ServerUser>>("Users") else client.get<Users>("Users/Query").items).sortedWith { a, b -> names.compare(a.name, b.name) }
    }

    suspend fun watching(): List<Watching> = client.get<List<Session>>("Sessions").mapNotNull { session ->
        val item = session.nowPlayingItem ?: return@mapNotNull null
        val length = item.runTimeTicks?.takeIf { it > 0 }
        Watching(
            session.id ?: return@mapNotNull null, session.userName.orEmpty(), session.deviceName ?: session.client.orEmpty(), listOfNotNull(item.seriesName, item.name).joinToString(" · "),
            length?.let { ((session.playState?.positionTicks ?: 0).toFloat() / it).coerceIn(0f, 1f) }, session.playState?.isPaused == true,
        )
    }

    /** An administrator cannot be shut out or limited from here: it may be the last one, or the person here. */
    fun canLimit(user: ServerUser) = !user.isAdministrator && user.id != account.userId

    suspend fun allow(user: ServerUser, permission: ServerUser.Permission, isOn: Boolean) = set(user, permission.key, JsonPrimitive(isOn))
    suspend fun disable(user: ServerUser, isOff: Boolean) = set(user, ServerUser.DISABLED, JsonPrimitive(isOff))
    suspend fun limit(user: ServerUser, streams: Int?) = set(user, ServerUser.STREAMS, JsonPrimitive(streams ?: 0))

    /** Changes one setting over what the server has now: another device may have changed the others. */
    private suspend fun set(user: ServerUser, key: String, value: JsonElement): ServerUser {
        val now = client.get<ServerUser>("Users/${user.id}")
        if (!canLimit(now) || now.policy.isEmpty()) throw ServerError.NotAllowed()
        val changed = now.copy(policy = JsonObject(now.policy + (key to value)))
        client.send("POST", "Users/${user.id}/Policy", body = EmbyJson.encodeToString(JsonObject.serializer(), changed.policy))
        return changed
    }

    /** The new user has a password from the start, or is not kept: without one, anyone could sign in. */
    suspend fun add(name: String, password: String) {
        require(password.isNotEmpty())
        if (isJellyfin) { client.send("POST", "Users/New", body = json("Name" to name, "Password" to password)); return }
        val user = client.post<ServerUser>("Users/New", json("Name" to name))
        try {
            client.send("POST", "Users/${user.id}/Password", body = json("Id" to user.id, "NewPw" to password))
        } catch (e: Exception) {
            withContext(NonCancellable) { try { client.send("DELETE", "Users/${user.id}") } catch (_: ServerError) {} }
            throw e
        }
    }
    private fun json(vararg all: Pair<String, String>) = buildJsonObject { all.forEach { (name, value) -> put(name, value) } }.toString()

    @Serializable private class Users(val items: List<ServerUser> = emptyList())
    @Serializable private class Session(val id: String? = null, val userName: String? = null, val deviceName: String? = null, val client: String? = null, val nowPlayingItem: Item? = null, val playState: State? = null)
    @Serializable private class Item(val name: String? = null, val seriesName: String? = null, val runTimeTicks: Long? = null)
    @Serializable private class State(val positionTicks: Long? = null, val isPaused: Boolean? = null)
}
