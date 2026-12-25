// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.data

import com.ari1008.tribune.catalog.CatalogPage
import com.ari1008.tribune.catalog.CatalogSource
import android.util.LruCache
import com.ari1008.tribune.alerts.LikedTitle
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.serialization.encodeToString
import okhttp3.OkHttpClient

enum class Sort(val by: String, val order: String) {
    TITLE("SortName", "Ascending"),
    ADDED("DateCreated,SortName", "Descending,Ascending"),
    RELEASED("PremiereDate,SortName", "Descending,Ascending"),
    RATING("CommunityRating,SortName", "Descending,Ascending"),
}

data class Row(val library: Library, val titles: List<Title>)
data class Home(val featured: Title?, val resume: List<Title>, val rows: List<Row>, val libraries: List<Library>)
data class TitlePage(val titles: List<Title>, val total: Int)

/** Everything Tribune asks a signed-in Emby server. */
class EmbyServer(val account: Account, device: Device, http: OkHttpClient) : TitleSource, CatalogSource {
    val client = EmbyClient(account.serverUrl.asHttpUrl(), account.token, device, http)
    val deviceId = device.id
    val downloads = EmbyDownloads(this)
    /** Names the server and the account, on this device only. */
    override val owner get() = "${account.serverId}|${account.userId}"
    private val map = TitleMapper(client)
    private val userItems = "Users/${account.userId}/Items"

    override val remembered = LruCache<String, Any>(60)

    private val _changes = MutableStateFlow(0)
    override val changes: StateFlow<Int> = _changes.asStateFlow()
    fun changed() = _changes.update { it + 1 }

    override suspend fun libraries(): List<Library> = client.get<ItemsResult>("Users/${account.userId}/Views").items.mapNotNull(map::library)

    /** A row that fails is left out; only a server that does not answer at all is an error. */
    suspend fun home(): Home = coroutineScope {
        val resume = async { runCatching { resume() }.getOrDefault(emptyList()) }
        val libraries = libraries()
        val rows = libraries.map { async { Row(it, runCatching { latest(it) }.getOrDefault(emptyList())) } }.awaitAll().filter { it.titles.isNotEmpty() }
        val candidates = rows.flatMap { it.titles.take(4) }.filter { it.backdrop != null && !it.played }
        val day = System.currentTimeMillis() / 86_400_000
        Home(candidates.getOrNull((day % candidates.size.coerceAtLeast(1)).toInt()) ?: resume.await().firstOrNull(), resume.await(), rows, libraries)
    }

    /** Emby's whole Continue Watching, the next episode of each series included. Empty without `MediaTypes`. */
    private suspend fun resume(): List<Title> =
        client.get<ItemsResult>("$userItems/Resume", "MediaTypes" to "Video", "Limit" to "24", FIELDS).items.map(map::title)

    private suspend fun latest(library: Library): List<Title> = client.get<List<EmbyItem>>(
        "$userItems/Latest", "ParentId" to library.id, "IncludeItemTypes" to types(library), "Limit" to "24", FIELDS,
    ).map(map::title)

    override suspend fun titles(library: Library, sort: Sort, unwatchedOnly: Boolean, start: Int, limit: Int): TitlePage {
        val result: ItemsResult = client.get(
            userItems, "ParentId" to library.id, "Recursive" to "true", "IncludeItemTypes" to types(library),
            "SortBy" to sort.by, "SortOrder" to sort.order, "Filters" to "IsUnplayed".takeIf { unwatchedOnly },
            "StartIndex" to "$start", "Limit" to "$limit", FIELDS,
        )
        return TitlePage(result.items.map(map::title), result.totalRecordCount)
    }

    override suspend fun entries(library: Library, start: Int, limit: Int): CatalogPage {
        val result: ItemsResult = client.get(
            userItems, "ParentId" to library.id, "Recursive" to "true", "IncludeItemTypes" to types(library), "SortBy" to "SortName", "SortOrder" to "Ascending",
            "StartIndex" to "$start", "Limit" to "$limit", "Fields" to "ProductionYear,CommunityRating,OfficialRating,Genres,People,Studios,ProductionLocations,ProviderIds",
        )
        return CatalogPage(result.items.map(map::entry), result.totalRecordCount, result.items.size)
    }
    /** The collections the server keeps, such as a saga. */
    suspend fun sagas(): List<Title> = client.get<ItemsResult>(
        userItems, "Recursive" to "true", "IncludeItemTypes" to "BoxSet", "SortBy" to "SortName", "Limit" to "300", FIELDS,
    ).items.map(map::title)
    suspend fun saga(id: String): List<Title> =
        client.get<ItemsResult>(userItems, "ParentId" to id, "SortBy" to "PremiereDate,SortName", FIELDS).items.map(map::title)

    override suspend fun search(text: String): List<Title> = client.get<ItemsResult>(
        userItems, "SearchTerm" to text, "Recursive" to "true", "IncludeItemTypes" to "Movie,Series,Episode", "Limit" to "60", FIELDS,
    ).items.map(map::title)

    /** The favourite films and series other catalogs also know. */
    suspend fun liked(): List<LikedTitle> = client.get<ItemsResult>(
        userItems, "Filters" to "IsFavorite", "Recursive" to "true", "IncludeItemTypes" to "Movie,Series", "Limit" to "200", "Fields" to "ProviderIds",
    ).items.mapNotNull { item -> Ids.of(item.providerIds).imdb?.let { LikedTitle(item.type == "Series", item.name.orEmpty(), it) } }

    override suspend fun favorites(): List<Title> = client.get<ItemsResult>(
        userItems, "Filters" to "IsFavorite", "Recursive" to "true", "IncludeItemTypes" to "Movie,Series,Video", "SortBy" to "SortName", "Limit" to "200", FIELDS,
    ).items.map(map::title)

    override suspend fun withPerson(id: String): List<Title> = client.get<ItemsResult>(
        userItems, "PersonIds" to id, "Recursive" to "true", "IncludeItemTypes" to "Movie,Series",
        "SortBy" to "ProductionYear,SortName", "SortOrder" to "Descending", FIELDS,
    ).items.map(map::title)

    override suspend fun identity(title: Title, version: String?): Identity? {
        val known = Identity.of(title) ?: return null
        val item: EmbyItem = client.get("$userItems/${title.id}")
        val source = item.mediaSources?.firstOrNull { it.id == version } ?: item.mediaSources?.firstOrNull()
        val own = Ids.of(item.providerIds)
        // An episode comes without its series' ids, which most services search by.
        val series = title.seriesId?.takeIf { title.kind == Kind.EPISODE }?.let { id -> runCatching { client.get<EmbyItem>("$userItems/$id") }.getOrNull() }
        return known.copy(
            year = if (known.episode == null) known.year else series?.productionYear, ids = if (known.episode == null) own else Ids.of(series?.providerIds),
            episode = known.episode?.copy(ids = own),
            // Emby names a source after its file when it does not tell the path.
            fileName = source?.path?.substringAfterLast('/')?.substringAfterLast('\\') ?: source?.name,
            framesPerSecond = source?.mediaStreams?.firstOrNull { it.type == "Video" }?.realFrameRate,
        )
    }

    /** The original file, to read a part of. */
    fun file(titleId: String, version: String?) =
        client.request("Videos/$titleId/stream", listOfNotNull("static" to "true", version?.let { "MediaSourceId" to it }))

    override suspend fun detail(id: String): TitleDetail = map.detail(client.get("$userItems/$id", "Fields" to "ChildCount"))

    /** Special episodes (season 0) go last. */
    override suspend fun seasons(seriesId: String): List<Title> =
        client.get<ItemsResult>("Shows/$seriesId/Seasons", "UserId" to account.userId, FIELDS).items.map(map::title)
            .sortedBy { if (it.seasonNumber == 0) Int.MAX_VALUE else it.seasonNumber ?: Int.MAX_VALUE - 1 }

    /**
     * An episode with no file is left out. Some servers call every episode that until it has been played once,
     * so when nothing else is left they are all kept.
     */
    override suspend fun episodes(seriesId: String, seasonId: String?): List<Title> {
        val listed = client.get<ItemsResult>("Shows/$seriesId/Episodes", "UserId" to account.userId, "SeasonId" to seasonId, FIELDS).items
        return listed.filter { it.locationType != "Virtual" }.ifEmpty { listed }.map(map::title)
    }

    override suspend fun nextUp(seriesId: String): Title? = client.get<ItemsResult>(
        "Shows/NextUp", "UserId" to account.userId, "SeriesId" to seriesId, "Limit" to "1", FIELDS,
    ).items.firstOrNull()?.let(map::title)

    override suspend fun similar(id: String): List<Title> =
        client.get<ItemsResult>("Items/$id/Similar", "UserId" to account.userId, "Limit" to "20", FIELDS).items.map(map::title)

    override suspend fun setPlayed(id: String, played: Boolean) {
        client.send(if (played) "POST" else "DELETE", "Users/${account.userId}/PlayedItems/$id")
        changed()
    }

    override suspend fun setFavorite(id: String, favorite: Boolean) {
        client.send(if (favorite) "POST" else "DELETE", "Users/${account.userId}/FavoriteItems/$id")
        changed()
    }

    // Playback

    suspend fun skips(id: String): List<SkipRange> = map.skips(client.get("$userItems/$id"))

    suspend fun playback(id: String, ask: (userId: String) -> PlaybackInfoRequest): PlaybackInfo {
        val info: PlaybackInfo = client.post("Items/$id/PlaybackInfo", EmbyJson.encodeToString(ask(account.userId)))
        // A version the server refuses is a 200 with nothing in it.
        if (info.mediaSources.isEmpty()) throw ServerError.NotPlayable()
        return info
    }

    fun fileUrl(titleId: String, source: EmbySource, session: String?): String = client.streamUrl(
        "Videos/${source.itemId ?: titleId}/stream",
        listOfNotNull("static" to "true", source.id?.let { "MediaSourceId" to it }, session?.let { "PlaySessionId" to it }),
    )

    fun subtitleUrl(titleId: String, source: EmbySource, index: Int): String =
        client.streamUrl("Videos/${source.itemId ?: titleId}/${source.id}/Subtitles/$index/0/Stream.srt", emptyList())

    /** Emby writes the resume point and the watched mark from these alone. */
    suspend fun report(event: String, report: PlaybackReport) {
        client.send("POST", "Sessions/Playing$event", body = EmbyJson.encodeToString(report))
    }

    /** Frees the server at once instead of after some minutes. */
    suspend fun stopConversion(session: String) {
        client.send("DELETE", "Videos/ActiveEncodings", listOf("DeviceId" to deviceId, "PlaySessionId" to session))
    }

    suspend fun signOut() { client.send("POST", "Sessions/Logout") }

    private fun types(library: Library) = when (library.kind) {
        Kind.MOVIE -> "Movie"
        Kind.SERIES -> "Series"
        else -> "Movie,Series,Video"
    }

    private companion object {
        val FIELDS = "Fields" to "ProductionYear,PremiereDate,ChildCount,CommunityRating,OfficialRating,Overview,Genres"
    }
}
