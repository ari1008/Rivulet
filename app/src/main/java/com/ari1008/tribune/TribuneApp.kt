// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import android.app.Application
import android.content.Context
import android.net.ConnectivityManager
import androidx.media3.common.util.Log
import androidx.media3.common.util.UnstableApi
import coil3.ImageLoader
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import com.ari1008.tribune.alerts.AlertCenter
import com.ari1008.tribune.alerts.LiveScores
import com.ari1008.tribune.alerts.PublicReleaseSource
import com.ari1008.tribune.cast.CastBrowser
import com.ari1008.tribune.cast.CastController
import com.ari1008.tribune.cast.CastService
import com.ari1008.tribune.catalog.CatalogFiles
import com.ari1008.tribune.catalog.FilmAwards
import com.ari1008.tribune.catalog.LibraryCatalog
import com.ari1008.tribune.catalog.PlatformSource
import com.ari1008.tribune.catalog.StreamingGuide
import com.ari1008.tribune.data.Account
import com.ari1008.tribune.data.AccountStore
import com.ari1008.tribune.data.AllServers
import com.ari1008.tribune.data.EmbyServer
import com.ari1008.tribune.data.EmbySignIn
import com.ari1008.tribune.data.Identity
import com.ari1008.tribune.data.Kind
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.PlexRoute
import com.ari1008.tribune.data.PlexServer
import com.ari1008.tribune.data.PlexSignIn
import com.ari1008.tribune.data.ServerKind
import com.ari1008.tribune.data.ServerTag
import com.ari1008.tribune.data.SignedIn
import com.ari1008.tribune.data.TaggedServer
import com.ari1008.tribune.data.Title
import com.ari1008.tribune.data.TitleSource
import com.ari1008.tribune.data.Vault
import com.ari1008.tribune.data.owner
import com.ari1008.tribune.data.thisDevice
import com.ari1008.tribune.downloads.DownloadCenter
import com.ari1008.tribune.films.IptvFilms
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.live.LiveTv
import com.ari1008.tribune.live.SubscriptionLine
import com.ari1008.tribune.locks.AdultLock
import com.ari1008.tribune.locks.FolderLock
import com.ari1008.tribune.locks.LockCode
import com.ari1008.tribune.music.MusicPlayer
import com.ari1008.tribune.people.PeopleStore
import com.ari1008.tribune.people.Viewer
import com.ari1008.tribune.recording.RecordingCenter
import com.ari1008.tribune.recording.ServerRecorder
import com.ari1008.tribune.requests.RequestCenter
import com.ari1008.tribune.services.Ratings
import com.ari1008.tribune.services.ServiceHttp
import com.ari1008.tribune.services.ServiceKeys
import com.ari1008.tribune.sport.BroadcastGuide
import com.ari1008.tribune.sport.SportStore
import com.ari1008.tribune.sport.SportsDirectory
import com.ari1008.tribune.sport.SportsFeed
import com.ari1008.tribune.sport.SportsHttp
import com.ari1008.tribune.sport.SportsHub
import com.ari1008.tribune.subtitles.AddedSubtitles
import com.ari1008.tribune.subtitles.SubtitleAccounts
import com.ari1008.tribune.subtitles.SubtitleHttp
import com.ari1008.tribune.tracking.Scrobbler
import com.ari1008.tribune.tracking.TokenStore
import com.ari1008.tribune.tracking.Tracked
import com.ari1008.tribune.tracking.TrackingHub
import com.ari1008.tribune.tracking.TrackingService
import com.ari1008.tribune.transfer.Belongings
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.widgets.WidgetFeed
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okio.Path.Companion.toOkioPath

/** What lives as long as the app: the network, the sign-in and the work that must outlive a screen. */
@androidx.annotation.OptIn(UnstableApi::class)
class TribuneApp : Application(), SingletonImageLoader.Factory {
    private val plexRoute = PlexRoute()
    val http: OkHttpClient = OkHttpClient.Builder().addInterceptor(plexRoute).connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build()
    val background = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val device by lazy { thisDevice(this) }
    internal val vault by lazy { Vault(this) }
    private val accounts by lazy { AccountStore(vault) }
    val adults by lazy { AdultLock(getSharedPreferences("adult", Context.MODE_PRIVATE), LockCode(vault, "adultCode")) }
    /** The folders the person shut away, behind a code of their own. */
    val folderLock by lazy { FolderLock(getSharedPreferences("folderLock", Context.MODE_PRIVATE), LockCode(vault, "folderCode")) }
    /** Who shares the app. */
    val people: PeopleStore by lazy {
        PeopleStore(getSharedPreferences("people", Context.MODE_PRIVATE), switched = { sport.reload(); live.reload(); films.reload(); tracking.retryPending() }) { who ->
            sport.forget(who); live.forget(who); films.forget(who); hub(who).forget(); hubs.remove(who)
        }
    }
    private val viewer get() = people.state.value.suffix
    val live by lazy {
        LiveTv(this, vault, http, background, adults, folderLock, isMetered = { getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered ?: false }, inUse = { recordings.plans.value.mapTo(HashSet()) { it.channel.id } }, viewer = { viewer })
    }
    /** The films and series of the subscription, which are never mixed with the server's. */
    val films by lazy { IptvFilms(this, live, adults, background) { viewer } }

    /** The one stream a subscription often allows, and who has it. */
    val line = SubscriptionLine()
    val downloads by lazy { DownloadCenter(this, this, background) }

    val recordings by lazy { RecordingCenter(this, this, background) }
    val dispatcharr by lazy { ServerRecorder(vault, http, background) }

    val castDevices by lazy { CastBrowser(this) }
    /** The music, which goes on behind every page and with the screen off. */
    val music by lazy { MusicPlayer(this, background) }

    /** What plays on a Chromecast, for as long as it does. */
    val cast by lazy { CastController(http, background) { if (it) music.pause(); CastService.follow(this, it) } }

    private val services by lazy {
        // A key rides in some addresses, so nothing is kept, and a redirection must stay encrypted.
        SubtitleHttp(http.newBuilder().callTimeout(15, TimeUnit.SECONDS).followSslRedirects(false).testServices(this).build())
    }
    val subtitles by lazy { SubtitleAccounts(vault, services) }
    val added by lazy { AddedSubtitles(filesDir.resolve("subtitles")) }

    private val serviceHttp by lazy { ServiceHttp(http.newBuilder().callTimeout(25, TimeUnit.SECONDS).testServices(this).build()) }
    /** The person's keys for the services that ask for nothing else. */
    val keys by lazy { ServiceKeys(vault, serviceHttp) }
    /** The person's Seerr, at the address they typed. */
    val requests by lazy { RequestCenter(vault, ServiceHttp(http.newBuilder().callTimeout(30, TimeUnit.SECONDS).build()), background, { keys.mdbList }, { Belongings.isShared(this) }) }
    val ratings by lazy { Ratings { listOfNotNull(keys.mdbList, requests.client) } }

    /** The person's Trakt and Simkl accounts, and what they said of what they watched. */
    val tracking: TrackingHub get() = hub(viewer)
    /** One for each person: what is still on its way must not reach the next one's accounts. */
    private val hubs = HashMap<String?, TrackingHub>()
    private fun hub(who: String?) = hubs.getOrPut(who) {
        val tokens = object : TokenStore {
            override fun read(service: TrackingService) = vault.read(Viewer.key("tracking.${service.name}", who))
            override fun write(service: TrackingService, text: String?) = vault.write(Viewer.key("tracking.${service.name}", who), text)
        }
        TrackingHub(filesDir.resolve(Viewer.key("tracking", who) + ".json"), tokens, serviceHttp, background)
    }
    fun scrobbler() = Scrobbler<Title>(tracking, background, ::tracked) { title -> runCatching { source(server.value!!, title.id).after(title) != null }.getOrDefault(true) }
    /** A title as the services outside know it. Null for what they must not hear of. */
    suspend fun tracked(title: Title): Tracked? {
        val source = source(server.value ?: return null, title.id)
        if (source === films) {
            val (folders, isMarked) = films.place(title)
            if (adults.shield.value.copy(isOpen = false).hides(folders, isMarked)) return null
        }
        val known = runCatching { source.identity(title) }.getOrNull() ?: Identity.of(title) ?: return null
        // A panel's names are too loose to be matched without a number.
        return if (source === films && known.ids.isEmpty) null else Tracked.of(known, title.kind == Kind.MOVIE)
    }

    /** The server's films and series, on the device: the instant search and the collections. */
    val catalog by lazy {
        val region = resources.configuration.locales[0].country.ifEmpty { "FR" }
        val guide = StreamingGuide(cacheDir.resolve("streaming-$region.json"), background) { keys.tmdb?.let { tmdb -> PlatformSource { isFilm, id -> tmdb.platforms(isFilm, id, region) } } }
        val awards by lazy { runCatching { FilmAwards.read(assets.open("film_awards.json").bufferedReader().use { it.readText() }) }.getOrDefault(FilmAwards()) }
        LibraryCatalog(CatalogFiles(cacheDir.resolve("catalog")), guide, { awards }, background)
    }

    // Sport

    private val sportHttp by lazy { http.newBuilder().callTimeout(25, TimeUnit.SECONDS).testServices(this).build() }
    private val sportsHttp by lazy { SportsHttp(sportHttp) }
    val sport by lazy { SportStore(getSharedPreferences("sport", Context.MODE_PRIVATE)) { viewer } }
    val sports: SportsFeed by lazy { SportsDirectory(sportsHttp) }
    val broadcasts by lazy { BroadcastGuide(live, background) }
    val sportsHub by lazy { SportsHub(sports, broadcasts, sport) }
    val releases by lazy { PublicReleaseSource(sportsHttp) { resources.configuration.locales[0].language } }
    val alerts by lazy { AlertCenter(this) }
    /** A score in a notification must be of now, or say that it is not. */
    val scores by lazy { LiveScores(this, SportsDirectory(SportsHttp(sportHttp, reusesOldAnswers = false))) }

    val widgets by lazy { WidgetFeed(this) }

    /** Who a title belongs to, from its id alone. */
    fun source(server: MediaServer, id: String): TitleSource = if (id.startsWith(PanelId.SOURCE)) films else server
    val signIn by lazy { EmbySignIn(http, device) }
    val plexSignIn by lazy { PlexSignIn(http.newBuilder().callTimeout(20, TimeUnit.SECONDS).testServices(this).build(), http, device) }

    /** A page asked for from outside the app, by a notification. */
    val asked = MutableStateFlow<Page?>(null)

    private val _server = MutableStateFlow<MediaServer?>(null)
    /** Every server signed in to, as one; null when there is none. */
    val server = _server.asStateFlow()
    private var signedIn = SignedIn()
    /** What keeps several servers together, for as long as they are the same ones. */
    private var together: CoroutineScope? = null

    override fun onCreate() {
        super.onCreate()
        // The player writes stream addresses in its errors, and those hold the token.
        Log.setLogLevel(Log.LOG_LEVEL_OFF)
        signedIn = accounts.load()
        gather()
        tracking.retryPending()
        downloads.start()
        recordings.start()
        alerts.start()
        widgets.start()
    }

    private fun open(account: Account, tag: ServerTag?): MediaServer {
        val server = when (account.kind) {
            ServerKind.PLEX -> PlexServer(account, device, http, plexRoute, tag) { known -> plexSignIn.again(known)?.also { withContext(Dispatchers.Main) { keep(signedIn.updated(it)) } } }.also { background.launch { it.settle() } }
            else -> EmbyServer(account, device, http)
        }
        return if (tag == null) server else TaggedServer(server, tag)
    }

    private fun keep(accounts: SignedIn) { signedIn = accounts; this.accounts.save(accounts) }

    /** Makes one server of all those signed in to. Those already open stay as they are, but for [fresh]. */
    private fun gather(fresh: String? = null) {
        val open = _server.value?.parts.orEmpty().filter { it.owner != fresh }.associateBy { it.owner }
        val servers = signedIn.accounts.map { open[it.owner] ?: open(it, signedIn.tag(it.owner)) }
        together?.cancel()
        together = null
        _server.value = if (servers.size < 2) servers.firstOrNull() else AllServers(servers, CoroutineScope(SupervisorJob(background.coroutineContext[Job]) + Dispatchers.Main.immediate).also { together = it })
        catalog.follow(_server.value)
    }

    /** Beside the servers already there, or in the place of the old sign-in to the same one. */
    fun signedIn(account: Account) {
        keep(signedIn.with(account))
        gather(fresh = account.owner)
    }

    /** [leaving] is one of the server's parts. */
    fun signOut(leaving: MediaServer) {
        music.stop()
        keep(signedIn.without(leaving.owner))
        gather()
        background.launch(Dispatchers.IO) { CatalogFiles(cacheDir.resolve("catalog")).remove(leaving.owner) }
        // The server may be off: the device is signed out either way.
        if (!Belongings.isShared(this)) background.launch { runCatching { 
            // Two Plex servers may share the one sign-in to plex.tv.
            if (leaving.account.kind != ServerKind.PLEX) leaving.signOut() else if (signedIn.accounts.none { it.kind == ServerKind.PLEX }) plexSignIn.signOut(leaving.account)
         } }
    }

    override fun newImageLoader(context: Context): ImageLoader = ImageLoader.Builder(context)
        .components { add(OkHttpNetworkFetcherFactory(callFactory = { http })) }
        .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.20).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("pictures").toOkioPath()).maxSizeBytes(200L * 1024 * 1024).build() }
        .crossfade(true).build()
}
