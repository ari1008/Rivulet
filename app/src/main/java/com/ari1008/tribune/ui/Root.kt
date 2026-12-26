// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.ui

import androidx.compose.runtime.setValue
import com.ari1008.tribune.recording.LineCheck
import com.ari1008.tribune.people.OwnLivePage
import com.ari1008.tribune.people.OwnUserPage
import com.ari1008.tribune.people.PersonPage
import com.ari1008.tribune.people.WhoPage
import com.ari1008.tribune.manage.ManagePage
import com.ari1008.tribune.manage.ManageUserPage
import com.ari1008.tribune.manage.NewUserPage
import com.ari1008.tribune.people.PeopleStore
import com.ari1008.tribune.people.Access
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.alerts.AlertsPage
import com.ari1008.tribune.cast.CastAway
import com.ari1008.tribune.cast.CastBar
import com.ari1008.tribune.cast.CastPage
import com.ari1008.tribune.catalog.CollectionKind
import com.ari1008.tribune.catalog.CollectionPage
import com.ari1008.tribune.catalog.CollectionsPage
import com.ari1008.tribune.catalog.SagaPage
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.films.PanelId
import com.ari1008.tribune.live.CatchUpPage
import com.ari1008.tribune.live.LiveFoldersPage
import com.ari1008.tribune.live.LivePage
import com.ari1008.tribune.live.LiveSettingsPage
import com.ari1008.tribune.live.MultiviewPage
import com.ari1008.tribune.live.ReplayId
import com.ari1008.tribune.live.WatchPage
import com.ari1008.tribune.music.AlbumPage
import com.ari1008.tribune.music.ArtistPage
import com.ari1008.tribune.music.MusicBar
import com.ari1008.tribune.music.MusicGenrePage
import com.ari1008.tribune.music.MusicSearchPage
import com.ari1008.tribune.music.PlayingPage
import com.ari1008.tribune.music.PlaylistPage
import com.ari1008.tribune.people.PeoplePage
import com.ari1008.tribune.photos.PhotoList
import com.ari1008.tribune.photos.PhotoMapPage
import com.ari1008.tribune.photos.PhotoViewPage
import com.ari1008.tribune.photos.PhotosPage
import com.ari1008.tribune.player.PlayerPage
import com.ari1008.tribune.player.RecordedId
import com.ari1008.tribune.recording.LineGuard
import com.ari1008.tribune.recording.RecorderPage
import com.ari1008.tribune.recording.RecordingsPage
import com.ari1008.tribune.requests.RequestsPage
import com.ari1008.tribune.requests.SeerrAccountPage
import com.ari1008.tribune.requests.TitleKey
import com.ari1008.tribune.requests.WantedPage
import com.ari1008.tribune.sport.LeaguePage
import com.ari1008.tribune.sport.MatchPage
import com.ari1008.tribune.sport.SportBrowsePage
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportPage
import com.ari1008.tribune.sport.SportTeam
import com.ari1008.tribune.sport.TeamPage
import com.ari1008.tribune.tonight.TonightPage
import com.ari1008.tribune.tracking.RatingSheet
import com.ari1008.tribune.tracking.TrackingPage
import com.ari1008.tribune.transfer.ReceiveForm
import com.ari1008.tribune.transfer.SendPage
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Serializable
sealed interface Page {
    @Serializable data object Home : Page
    @Serializable data object Live : Page
    /** A channel, and the folder whose other channels Up and Down go to. */
    @Serializable data class Watch(val channel: String, val group: String) : Page
    /** The sport of a day. */
    @Serializable data object Sport : Page
    @Serializable data object SportBrowse : Page
    @Serializable data object Alerts : Page
    @Serializable data class Match(val event: SportEvent) : Page
    @Serializable data class League(val id: String) : Page
    @Serializable data class Team(val team: SportTeam) : Page
    /** Several channels at once. */
    @Serializable data class Multiview(val channels: List<String> = emptyList()) : Page
    @Serializable data class Library(val id: String? = null) : Page
    @Serializable data object Search : Page
    @Serializable data object Account : Page
    /** The code of the lock on pornography, and its folders once it is open. */
    @Serializable data object Adults : Page
    /** The code of the folders shut away. With a folder, the one to shut first. */
    @Serializable data class FolderCode(val folder: String? = null) : Page
    /** What a channel showed and can still be seen. */
    @Serializable data class CatchUp(val channel: String) : Page
    @Serializable data object LiveSettings : Page
    @Serializable data object LiveFolders : Page
    /** What is kept on this device. */
    @Serializable data object Downloads : Page
    /** What records, on this device and on Dispatcharr. */
    @Serializable data object Recordings : Page
    /** The person's Dispatcharr. */
    @Serializable data object Recorder : Page
    /** The accounts with the subtitle services. */
    @Serializable data object Subtitles : Page
    /** The remote control of what plays on a Chromecast. */
    @Serializable data object Cast : Page
    /** The titles sorted by service, mood, award, person… */
    @Serializable data object Collections : Page
    @Serializable data class Collection(val kind: CollectionKind) : Page
    /** A collection the server keeps. */
    @Serializable data class Saga(val id: String, val name: String) : Page
    @Serializable data object Tonight : Page
    /** The accounts with the services that rate titles or know where they stream. */
    @Serializable data object Services : Page
    /** What the person asks their Seerr for; [search] opens on a search. */
    @Serializable data class Requests(val search: String? = null) : Page
    @Serializable data class Wanted(val key: TitleKey) : Page
    @Serializable data object SeerrAccount : Page
    /** This device's settings, given to another. */
    @Serializable data object SendSettings : Page
    @Serializable data object ReceiveSettings : Page
    /** Who shares the app. */
    @Serializable data object People : Page
    /** One of them: their code, and what the first person lets them do. */
    @Serializable data class PersonSettings(val id: String) : Page
    /** The server user someone gets of their own. */
    @Serializable data class OwnUser(val who: String, val server: String) : Page
    /** Who watches what, the requests to answer and the servers' users, for whoever runs a server. */
    @Serializable data object Manage : Page
    @Serializable data class ManageUser(val owner: String, val user: String) : Page
    @Serializable data class NewUser(val owner: String) : Page
    /** The subscription someone adds for themselves. */
    @Serializable data object OwnLive : Page
    @Serializable data object AddServer : Page
    /** Trakt, Simkl and Letterboxd. */
    @Serializable data object Tracking : Page
    @Serializable data class Detail(val id: String) : Page
    /** The songs, albums and artists of a server. */
    @Serializable data class Album(val id: String) : Page
    @Serializable data class Artist(val id: String) : Page
    @Serializable data class MusicList(val id: String, val name: String) : Page
    @Serializable data class MusicGenre(val library: String, val id: String, val name: String) : Page
    @Serializable data object MusicSearch : Page
    @Serializable data class Photos(val name: String, val list: PhotoList) : Page
    @Serializable data class PhotoMap(val library: String) : Page
    /** One photo of a list, or all of them in turn. */
    @Serializable data class PhotoView(val list: PhotoList, val id: String? = null, val slides: Boolean = false) : Page
    /** The song that plays. */
    @Serializable data object Playing : Page
    @Serializable data class Person(val id: String, val name: String) : Page
    @Serializable data class Play(val id: String, val version: String? = null, val atMs: Long? = null, /** The match whose score may show once this was seen to its end. */ val reveals: String? = null) : Page
}

/** The pages opened one over the other. Survives the system closing the app behind another one. */
@Stable
class Navigator(first: List<Page>) {
    val pages = mutableStateListOf<Page>().apply { addAll(first) }
    val top get() = pages.last()
    fun open(page: Page) { if (top != page) pages.add(page) }
    fun replace(page: Page) { pages[pages.lastIndex] = page }
    fun back() { if (pages.size > 1) pages.removeAt(pages.lastIndex) }
    /** A main tab replaces everything, with Home left under the others so that Back ends there. */
    fun tab(page: Page) {
        pages.clear()
        if (page != Page.Home) pages.add(Page.Home)
        pages.add(page)
    }

    companion object {
        val saver = Saver<Navigator, String>({ Json.encodeToString(it.pages.toList()) }, { Navigator(Json.decodeFromString(it)) })
    }
}

private data class Tab(val page: Page, val label: Int, val icon: ImageVector)
private val TABS = listOf(
    Tab(Page.Home, R.string.tab_home, Icons.home),
    Tab(Page.Live, R.string.tab_live, Icons.live),
    Tab(Page.Sport, R.string.sport, Icons.trophy),
    Tab(Page.Library(), R.string.tab_library, Icons.library),
    Tab(Page.Search, R.string.tab_search, Icons.search),
    Tab(Page.Account, R.string.tab_account, Icons.person),
)

@Composable
fun TribuneRoot(app: TribuneApp) = TribuneTheme {
    val server by app.server.collectAsStateWithLifecycle()
    Box(Modifier.fillMaxSize().background(Palette.background)) {
        val current = server
        if (current == null) SignInPage(app)
        else {
            val people by app.people.state.collectAsStateWithLifecycle()
            val question by app.people.question.collectAsStateWithLifecycle()
            val subscription by app.subscription.collectAsStateWithLifecycle()
            // Every page starts afresh for whoever takes the app; the same person finds theirs where they left them.
            val pages = rememberSaveableStateHolder()
            var here by rememberSaveable { mutableStateOf(people.activeId) }
            if (here != people.activeId) { pages.removeState(here); here = people.activeId }
            if (question != PeopleStore.Question.NONE) WhoPage(app)
            else pages.SaveableStateProvider(here) {
                key(here) {
                    val hasLive by subscription.live.hasSource.collectAsStateWithLifecycle()
                    SignedIn(app, current, Access(people, people.isManager || hasLive, people.isManager || !subscription.isHome))
                }
            }
        }
    }
}

@Composable
private fun SignedIn(app: TribuneApp, server: MediaServer, access: Access) {
    val navigator = rememberSaveable(server, saver = Navigator.saver) { Navigator(listOf(Page.Home)) }
    val saved = rememberSaveableStateHolder()
    BackHandler(navigator.pages.size > 1) { navigator.back() }

    // A notification was pressed.
    val asked by app.asked.collectAsStateWithLifecycle()
    LaunchedEffect(asked) { asked?.let { app.asked.value = null; navigator.open(it) } }

    val page = navigator.top.takeIf { access.allows(it) && !(it is Page.Play && app.downloads.isNotForChild(it.id)) } ?: Page.Home
    // The remote control takes the place of the player.
    val remote = { navigator.back(); navigator.open(Page.Cast) }
    if (page is Page.Play) {
        key(page) {
            // Decided as the page opens: sending what plays here to a TV must not send it twice.
            val away = remember { app.cast.isActive && !page.id.startsWith(PanelId.SOURCE) && !RecordedId.isOne(page.id) && !ReplayId.isOne(page.id) }
            if (away) CastAway(app, server, page, onDone = remote, onClose = navigator::back)
            else {
                val player = @Composable { PlayerPage(app, server, page, onClose = navigator::back, onCast = remote, onOther = { navigator.back(); navigator.open(it) }) }
                // A downloaded film takes no stream.
                val takesLine = remember { ReplayId.isOne(page.id) || page.id.startsWith(PanelId.SOURCE) && app.downloads.ready(app.films.owner, page.id) == null }
                if (takesLine) LineCheck(app, null, navigator::back) { LineGuard(app, navigator::back, player) } else player()
            }
        }
        return
    }
    if (page is Page.Watch) {
        key(page) {
            val away = remember { app.cast.isActive }
            LineCheck(app, page.channel, navigator::back) { if (away) LineGuard(app, navigator::back) { CastAway(app, server, page, onDone = remote, onClose = navigator::back) } else WatchPage(app, page, onCast = remote, onOpen = { if (it is Page.Multiview) navigator.replace(it) else navigator.open(it) }, onClose = navigator::back) }
        }
        return
    }
    if (page is Page.Multiview) {
        LineCheck(app, null, navigator::back) { LineGuard(app, navigator::back) { MultiviewPage(app, page.channels, navigator) } }
        return
    }
    if (page is Page.Cast) {
        CastPage(app, onClose = navigator::back, onHere = { navigator.back(); navigator.open(it) })
        return
    }
    if (page is Page.PhotoView) {
        key(page) { PhotoViewPage(server.of(page.list.library), page, navigator) }
        return
    }
    // Never over the player: only once it has closed.
    val toRate by app.tracking.toRate.collectAsStateWithLifecycle()
    toRate?.let { RatingSheet(app.tracking, it) { app.tracking.toRate.value = null } }
    val tab = TABS.firstOrNull { it.page::class == page::class }
    val metrics = LocalMetrics.current
    val content = @Composable {
        saved.SaveableStateProvider("${navigator.pages.size}:$page") {
            // Null until something was focused here: the page then says what comes first.
            val memory = rememberSaveable { mutableStateOf<String?>(null) }
            CompositionLocalProvider(LocalFocusMemory provides memory) {
                when (page) {
                    Page.Home -> HomePage(app, server, navigator)
                    Page.Live -> LivePage(app, navigator)
                    Page.Sport -> SportPage(app, navigator)
                    Page.SportBrowse -> SportBrowsePage(app, navigator)
                    Page.Alerts -> AlertsPage(app, navigator)
                    is Page.Match -> MatchPage(app, page.event, navigator)
                    is Page.League -> LeaguePage(app, page.id, navigator)
                    is Page.Team -> TeamPage(app, page.team, navigator)
                    is Page.Library -> LibraryPage(app, server, page.id, navigator)
                    Page.Search -> SearchPage(app, server, navigator)
                    Page.Account -> AccountPage(app, server, access, navigator)
                    Page.Downloads -> DownloadsPage(app, server, navigator)
                    Page.Recordings -> RecordingsPage(app, navigator)
                    Page.Recorder -> RecorderPage(app, navigator)
                    Page.Subtitles -> SubtitlesPage(app, navigator)
                    Page.Adults -> AdultPage(app, navigator)
                    is Page.FolderCode -> FolderCodePage(app, page.folder, navigator)
                    is Page.CatchUp -> CatchUpPage(app, page.channel, navigator)
                    Page.LiveSettings -> LiveSettingsPage(app, navigator)
                    Page.LiveFolders -> LiveFoldersPage(app, navigator)
                    Page.Collections -> CollectionsPage(app, server, navigator)
                    is Page.Collection -> CollectionPage(app, page.kind, navigator)
                    is Page.Saga -> SagaPage(server, page, navigator)
                    Page.Tonight -> TonightPage(app, server, navigator)
                    Page.Services -> ServicesPage(app, navigator)
                    is Page.Requests -> RequestsPage(app, page.search, navigator)
                    is Page.Wanted -> WantedPage(app, server, page.key, navigator)
                    Page.SeerrAccount -> SeerrAccountPage(app, navigator)
                    Page.SendSettings -> SendPage(app, navigator)
                    Page.ReceiveSettings -> FormPage(stringResource(R.string.transfer_receive), navigator) { ReceiveForm(app) }
                    Page.AddServer -> FormPage(stringResource(R.string.server_add), navigator) { SignInForms(app, takesFocus = true) }
                    Page.People -> PeoplePage(app, navigator)
                    is Page.PersonSettings -> PersonPage(app, page.id, access, navigator)
                    is Page.OwnUser -> OwnUserPage(app, page.who, page.server, navigator)
                    Page.OwnLive -> OwnLivePage(app, navigator)
                    Page.Manage -> ManagePage(app, navigator)
                    is Page.ManageUser -> ManageUserPage(app, page.owner, page.user, navigator)
                    is Page.NewUser -> NewUserPage(app, page.owner, navigator)
                    Page.Tracking -> TrackingPage(app, navigator)
                    is Page.Detail -> DetailPage(app, app.source(server, page.id), page.id, navigator)
                    is Page.Person -> PersonPage(app, server, page, navigator)
                    is Page.Album -> AlbumPage(app, server, page.id, navigator)
                    is Page.Artist -> ArtistPage(app, server, page.id, navigator)
                    is Page.MusicList -> PlaylistPage(app, server, page, navigator)
                    is Page.MusicGenre -> MusicGenrePage(server, page, navigator)
                    Page.MusicSearch -> MusicSearchPage(app, server, navigator)
                    Page.Playing -> PlayingPage(app, navigator)
                    is Page.PhotoMap -> PhotoMapPage(server.of(page.library), page.library, navigator)
                    is Page.Photos -> PhotosPage(server.of(page.list.library), page, navigator)
                    is Page.Play, is Page.Watch, is Page.Multiview, is Page.PhotoView, Page.Cast -> Unit
                }
            }
        }
    }
    val bars = @Composable {
        // On a phone the tabs are below, and keep clear of the system's bar themselves.
        if (app.music.song != null || app.cast.item != null) Column(if (metrics.isPhone) Modifier else Modifier.background(Palette.raised).navigationBarsPadding()) {
            CastBar(app) { navigator.open(Page.Cast) }
            MusicBar(app) { navigator.open(Page.Playing) }
        }
    }
    when {
        // A song has the whole screen, as a film does.
        page == Page.Playing -> content()
        metrics.isPhone -> Column {
            Box(Modifier.weight(1f)) { content() }
            bars()
            BottomBar(tab, access, navigator)
        }
        // A page opened from another has the whole screen, and Back to leave it.
        tab == null -> Column { Box(Modifier.weight(1f)) { content() }; bars() }
        metrics.isTv -> Column {
            TopBar(tab, access, navigator, Modifier.padding(top = 20.dp, bottom = 10.dp).align(Alignment.CenterHorizontally))
            Box(Modifier.weight(1f)) { content() }
            bars()
        }
        else -> Box {
            Column { Box(Modifier.weight(1f)) { content() }; bars() }
            TopBar(tab, access, navigator, Modifier.statusBarsPadding().padding(start = metrics.margin, top = 12.dp))
        }
    }
}

@Composable
private fun BottomBar(tab: Tab?, access: Access, navigator: Navigator) {
    Row(Modifier.fillMaxWidth().background(Color(0xFF101012)).navigationBarsPadding().padding(vertical = 6.dp), Arrangement.SpaceEvenly) {
        // Five is what fits: Sport opens from Live, or takes its place for who has none.
        TABS.filter { it.page != if (access.hasLive) Page.Sport else Page.Live }.forEach { item ->
            val here = item == tab || access.hasLive && item.page == Page.Live && tab?.page == Page.Sport
            Pressable({ navigator.tab(item.page) }, Modifier.weight(1f)) {
                Column(Modifier.fillMaxWidth().padding(vertical = 6.dp), Arrangement.spacedBy(4.dp), Alignment.CenterHorizontally) {
                    val ink = if (here) Palette.text else Palette.secondary
                    Icon(item.icon, null, Modifier.size(24.dp), ink)
                    Text(stringResource(item.label), color = ink, style = Type.small.copy(fontSize = 11.sp), maxLines = 1)
                }
            }
        }
    }
}

@Composable
private fun TopBar(tab: Tab?, access: Access, navigator: Navigator, modifier: Modifier) {
    // Coming up from a page, the remote lands on that page's tab and not on the nearest one.
    val current = remember { FocusRequester() }
    val enter = if (tab == null) Modifier else Modifier.focusProperties { onEnter = { current.requestFocus() } }.focusGroup()
    Row(modifier.then(enter).background(Palette.surface.copy(alpha = 0.92f), CircleShape).padding(3.dp), verticalAlignment = Alignment.CenterVertically) {
        TABS.filter { access.allows(it.page) }.forEach { item ->
            val here = item == tab
            Pressable({ if (!here || navigator.top != item.page) navigator.tab(item.page) }, if (here) Modifier.focusRequester(current) else Modifier, CircleShape, grows = false, label = stringResource(item.label)) { focused ->
                // On a TV white is where the remote is, as for the chips.
                val white = if (LocalMetrics.current.isTv) focused else here
                val ink = if (white) Palette.onWhite else Palette.text
                Box(Modifier.background(if (white) Color.White else if (here) Palette.raised else Color.Transparent).padding(horizontal = 16.dp, vertical = 8.dp), Alignment.Center) {
                    if (item.page == Page.Search || item.page == Page.Account) Icon(item.icon, null, Modifier.size(20.dp), ink)
                    else Text(stringResource(item.label), color = ink, style = Type.label)
                }
            }
        }
    }
}
