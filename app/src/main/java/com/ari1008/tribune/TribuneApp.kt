// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import kotlinx.coroutines.flow.StateFlow
import com.ari1008.tribune.data.EmbyClient
import com.ari1008.tribune.live.Subscription
import com.ari1008.tribune.manage.HomeManager
import com.ari1008.tribune.manage.ServerAdmin
import okhttp3.HttpUrl.Companion.toHttpUrl
import com.ari1008.tribune.data.ChildSafeServer
import com.ari1008.tribune.catalog.ChildCatalog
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
        PeopleStore(getSharedPreferences("people", Context.MODE_PRIVATE), { LockCode(vault, "code_$it") }, ::personChanged) { who ->
            sport.forget(who); home.live.forget(who); home.films.forget(who); hub(who).forget(); hubs.remove(who)
            requests(who).signOut(); centers.remove(who)
            recordings.removeAll(who); subscriptions.remove(who)?.discard()
            accounts.keepOwn(who, emptyList())
        }
    }
    private fun personChanged() {
        adults.shut(); folderLock.shut(); music.stop()
        _subscription.value = theirs()
        sport.reload(); subscriptions.values.forEach { it.live.reload(); it.films.reload() }; tracking.retryPending()
        gather()
    }
    private val viewer get() = people.state.value.suffix

    // Live TV: the home's subscription, and one each person may add for themselves

    private val subscriptions = HashMap<String?, Subscription>()
    /** [who] added it for themselves; null for the home's. */
    fun subscription(who: String?): Subscription = subscriptions.getOrPut(who) {
        val live = LiveTv(this, vault, http, background, adults, folderLock, isMetered = { getSystemService(ConnectivityManager::class.java)?.isActiveNetworkMetered ?: false }, inUse = { recordings.plans.value.filter { it.who == who }.mapTo(HashSet()) { it.channel.id } }, viewer = { viewer }, own = who)
        val broadcasts = BroadcastGuide(live, background)
        Subscription(who, live, IptvFilms(this, live, adults, background, who) { viewer }, broadcasts, SportsHub(sports, broadcasts, sport))
    }
    val home get() = subscription(null)
    /** The home's for who was given it, or else their own, which may have nothing in it. */
    private fun theirs(): Subscription {
        val people = people.state.value
        return if (people.isManager || people.active?.seesLive == true && home.live.hasSource.value) home else subscription(people.suffix)
    }
    private val _subscription by lazy { MutableStateFlow(theirs()) }
    /** What the person here watches. */
    val subscription: StateFlow<Subscription> get() = _subscription
    val live get() = subscription.value.live
    /** The films and series of the subscription, which are never mixed with the server's. */
    val films get() = subscription.value.films
    /** Whose films are kept on this device: they go on downloading whoever is here. */
    fun films(owner: String): IptvFilms? = listOf(home, subscription.value).firstOrNull { it.films.owner == owner }?.films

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
    val requests: RequestCenter get() = requests(viewer)
    /** One account for each person: the server then knows who asked. */
    private val centers = HashMap<String?, RequestCenter>()
    private val requestHttp by lazy { ServiceHttp(http.newBuilder().callTimeout(30, TimeUnit.SECONDS).build()) }
    fun requests(who: String?) = centers.getOrPut(who) { RequestCenter(vault, requestHttp, background, { keys.mdbList }, { Belongings.isShared(this) }, who) }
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
        val films = this.films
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
    val broadcasts get() = subscription.value.broadcasts
    val sportsHub get() = subscription.value.hub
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

    private var openedFor: Int? = null

    private fun open(account: Account, tag: ServerTag?, age: Int?): MediaServer {
        val whole = when (account.kind) {
            ServerKind.PLEX -> PlexServer(account, device, http, plexRoute, tag) { known -> plexSignIn.again(known)?.also { withContext(Dispatchers.Main) { moved(it) } } }.also { background.launch { it.settle() } }
            else -> EmbyServer(account, device, http)
        }
        val server = age?.let { ChildSafeServer(whole, it) } ?: whole
        return if (tag == null) server else TaggedServer(server, tag)
    }
    private fun moved(account: Account) {
        keep(signedIn.updated(account))
        for (person in people.state.value.viewers) person.suffix?.let { who ->
            val own = accounts.own(who)
            if (own.any { it.owner == account.owner }) accounts.keepOwn(who, own.map { if (it.owner == account.owner) account else it })
        }
    }

    private fun keep(accounts: SignedIn) { signedIn = accounts; this.accounts.save(accounts) }

    /** Makes one server of all those signed in to. Those already open stay as they are, but for [fresh]. */
    private fun gather(fresh: String? = null) {
        // The same servers seen by a child are others.
        val age = people.state.value.childAge
        val open = if (age != openedFor) emptyMap() else _server.value?.parts.orEmpty().filter { it.owner != fresh }.associateBy { it.owner }
        openedFor = age
        val servers = signedIn.seenBy(accounts.own(viewer)).map { open[it.owner] ?: open(it, signedIn.tag(it.owner), age) }
        together?.cancel()
        together = null
        _server.value = if (servers.size < 2) servers.firstOrNull() else AllServers(servers, CoroutineScope(SupervisorJob(background.coroutineContext[Job]) + Dispatchers.Main.immediate).also { together = it })
        catalog.follow(_server.value?.let { if (age == null) it else ChildCatalog(it, age) })
        others.clear()
    }

    private val others = HashMap<String, MediaServer?>()
    /** A server by the account that signed in to it, whoever is here: what someone began to download goes on. */
    fun server(owner: String): MediaServer? = _server.value?.parts?.firstOrNull { it.owner == owner } ?: others.getOrPut(owner) {
        (signedIn.accounts + people.state.value.viewers.flatMap { accounts.own(it.suffix) }).firstOrNull { it.owner == owner }?.let { open(it, signedIn.tag(owner), null) }
    }

    /** What the first person runs for everyone. */
    val manager by lazy { HomeManager({ signedIn.accounts }, { ServerAdmin(it, EmbyClient(it.serverUrl.toHttpUrl(), it.token, device, http, it.kind)) }) { requests(null) } }

    /** The servers of the home, which the first person signed in to. */
    val homeAccounts: List<Account> get() = signedIn.accounts
    /** The server users someone has of their own; the first person's serve for the rest. */
    fun ownAccounts(who: String): List<Account> = accounts.own(who)
    fun giveAccount(who: String, account: Account) = accounts.keepOwn(who, accounts.own(who).filter { it.serverId != account.serverId } + account)
    fun takeAccount(who: String, server: String) = accounts.keepOwn(who, accounts.own(who).filter { it.serverId != server })

    /** Signs in again to one of the home's servers, which proves it is the first person. False for any other account. */
    fun provedFirst(account: Account): Boolean {
        if (signedIn.accounts.none { it.owner == account.owner }) return false
        // The server may have replaced the old sign-in with this one.
        keep(signedIn.with(account)); gather(fresh = account.owner)
        people.forgetFirstCode()
        return true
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
        if (signedIn.accounts.none { it.serverId == leaving.account.serverId }) for (person in people.state.value.viewers) person.suffix?.let { takeAccount(it, leaving.account.serverId) }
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
