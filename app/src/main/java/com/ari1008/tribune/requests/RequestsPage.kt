// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.requests

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as cells
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Ids
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.services.Rating
import com.ari1008.tribune.services.ServiceError
import com.ari1008.tribune.ui.ActionButton
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Chip
import com.ari1008.tribune.ui.Field
import com.ari1008.tribune.ui.FormPage
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Message
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.PageHeader
import com.ari1008.tribune.ui.PageScroll
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.RatingsRow
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.SectionTitle
import com.ari1008.tribune.ui.Shelf
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.Waiting
import com.ari1008.tribune.ui.duration
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.openedPage
import com.ari1008.tribune.ui.remembersFocus
import com.ari1008.tribune.ui.shadeBottom
import com.ari1008.tribune.ui.shadeStart
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Null for a title nobody asked for: its card needs no mark. */
private val Availability.look: Pair<Int, ImageVector>? get() = when (this) {
    Availability.NOT_REQUESTED -> null
    Availability.WAITING -> R.string.request_waiting to Icons.clock
    Availability.PROCESSING -> R.string.request_processing to Icons.download
    Availability.PARTIAL -> R.string.request_partial to Icons.minus
    Availability.AVAILABLE -> R.string.request_available to Icons.check
    Availability.DECLINED -> R.string.request_declined to Icons.close
    Availability.FAILED -> R.string.request_failed to Icons.warning
    Availability.BLOCKED -> R.string.request_blocked to Icons.close
}

/** What the person asked for on their Seerr, and lists of what they could ask for. */
@Composable
fun RequestsPage(app: TribuneApp, first: String?, navigator: Navigator) {
    val m = LocalMetrics.current
    val center = app.requests
    val account by center.account.collectAsStateWithLifecycle()
    val feed by center.feed.collectAsStateWithLifecycle()
    val ideas by center.ideas.collectAsStateWithLifecycle()
    var text by rememberSaveable { mutableStateOf(first.orEmpty()) }
    var found by remember { mutableStateOf<List<SeerrTitle>?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(account, attempt) { center.load() }
    LaunchedEffect(text, attempt) {
        error = null
        if (text.isBlank()) { found = null; return@LaunchedEffect }
        delay(300)
        try { found = center.client?.search(text.trim()).orEmpty() } catch (e: ServiceError) { found = null; error = e }
    }
    val open = { title: SeerrTitle -> navigator.open(Page.Wanted(title.key)) }
    Column(Modifier.fillMaxSize().openedPage().imePadding(), Arrangement.spacedBy(12.dp)) {
        PageHeader(stringResource(R.string.requests), navigator::back)
        if (account == null) return@Column Message(stringResource(R.string.requests_none), action = stringResource(R.string.online_connect), onAction = { navigator.open(Page.SeerrAccount) })
        val shown = found
        // The keyboard of a TV must not open by itself: the field comes after the cards took the focus.
        if (!m.isTv || feed.hasLoaded) Field(text, { text = it }, stringResource(R.string.requests_search), KeyboardType.Text, modifier = Modifier.padding(horizontal = m.margin), last = true)
        when {
            text.isNotBlank() -> when {
                error != null -> Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ })
                shown == null -> Waiting()
                shown.isEmpty() -> Message(stringResource(R.string.nothing_found, text.trim()))
                else -> PageScroll { LazyVerticalGrid(
                    GridCells.Adaptive(if (m.isPhone) 104.dp else m.poster), Modifier.fillMaxSize(), contentPadding = PaddingValues(m.margin, 6.dp, m.margin, 24.dp),
                    verticalArrangement = Arrangement.spacedBy(m.gap), horizontalArrangement = Arrangement.spacedBy(m.gap),
                ) { cells(shown, key = { it.key.path }) { WantedCard(center, it, m.poster, Modifier.fillMaxWidth(), Modifier.remembersFocus("found:${it.key.path}")) { open(it) } } } }
            }
            feed.error != null -> {
                val isSignedOut = (feed.error as? SeerrError)?.reason == SeerrError.Reason.SIGNED_OUT
                Message(explain(feed.error!!), action = stringResource(if (isSignedOut) R.string.online_connect else R.string.retry), onAction = { if (isSignedOut) navigator.open(Page.SeerrAccount) else attempt++ })
            }
            !feed.hasLoaded -> Waiting()
            else -> PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
                val top = if (feed.requested.isNotEmpty()) "mine" else feed.rows.firstOrNull()?.first?.name ?: ideas.firstOrNull()?.first?.path
                if (feed.requested.isNotEmpty()) item("mine") {
                    Column {
                        SectionTitle(stringResource(R.string.requests_mine))
                        Shelf { items(feed.requested, key = { it.request.id }) { one ->
                            Column(Modifier.width(m.poster), Arrangement.spacedBy(6.dp)) {
                                WantedCard(center, one.title, m.poster, Modifier.fillMaxWidth(), Modifier.remembersFocus("mine:${one.request.id}", first = one === feed.requested[0]), one.request.availability) { open(one.title) }
                                one.request.availability.look?.let { Text(stringResource(it.first), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                            }
                        } }
                    }
                }
                fun row(id: String, title: @Composable () -> String, titles: List<SeerrTitle>) = item(id) {
                    Column(Modifier.padding(top = 18.dp)) {
                        SectionTitle(title())
                        Shelf { items(titles, key = { it.key.path }) { WantedCard(center, it, m.poster, Modifier.width(m.poster), Modifier.remembersFocus("$id:${it.key.path}", first = id == top && it === titles[0])) { open(it) } } }
                    }
                }
                for ((shelf, titles) in feed.rows) row(shelf.name, { stringResource(shelf.title) }, titles)
                for ((list, titles) in ideas) row(list.path, { list.text?.let { stringResource(it) } ?: list.name }, titles)
            } }
        }
    }
}

@Composable
private fun WantedCard(center: RequestCenter, listed: SeerrTitle, width: Dp, modifier: Modifier, spot: Modifier, state: Availability? = null, onOpen: () -> Unit) {
    // An idea is known by its name alone until its card shows.
    val title by produceState(listed, listed) { if (listed.poster == null) runCatching { center.title(listed.key) }.onSuccess { value = it } }
    val look = (state ?: title.availability).look
    val status = look?.let { stringResource(it.first) }
    Pressable(onOpen, modifier.aspectRatio(2f / 3f).then(spot), label = listOfNotNull(title.name, title.year, status).joinToString(", ")) {
        Artwork(title.poster, width, title.name, Modifier.fillMaxSize())
        if (look != null) Box(Modifier.align(Alignment.TopEnd).padding(6.dp).size(24.dp).background(Color.Black.copy(alpha = 0.7f), CircleShape), Alignment.Center) { Icon(look.second, null, Modifier.size(15.dp), Color.White) }
    }
}

/** A title Seerr knows, to ask for or to watch when the server has it. */
@Composable
fun WantedPage(app: TribuneApp, server: MediaServer, key: TitleKey, navigator: Navigator) {
    val center = app.requests
    val revision by center.revision.collectAsStateWithLifecycle()
    var title by remember { mutableStateOf<SeerrTitle?>(null) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(revision, attempt) {
        error = null
        try { title = center.title(key, fresh = true) } catch (e: ServiceError) { error = e }
    }
    val shown = title
    when {
        shown != null -> WantedContent(app, server, shown, navigator)
        error != null -> Message(explain(error!!), action = stringResource(R.string.retry), onAction = { attempt++ })
        else -> Waiting()
    }
}

@Composable
private fun WantedContent(app: TribuneApp, server: MediaServer, title: SeerrTitle, navigator: Navigator) {
    val m = LocalMetrics.current
    val screen = LocalConfiguration.current
    val scope = rememberCoroutineScope()
    val center = app.requests
    val feed by center.feed.collectAsStateWithLifecycle()
    val catalog by app.catalog.state.collectAsStateWithLifecycle()
    val copy = remember(title, catalog.titles) { RequestCenter.copy(title, app.catalog.entries) }
    val ratings by produceState(emptyList<Rating>(), title.key) { value = app.ratings.of(title.key.isFilm, Ids(tmdb = title.key.tmdb)) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    var choosing by remember { mutableStateOf(false) }
    fun ask(work: suspend () -> Unit) {
        if (busy) return
        busy = true; error = null
        scope.launch { try { work() } catch (e: ServiceError) { error = e } finally { busy = false } }
    }
    val waiting = feed.requested.filter { it.request.key == title.key && it.request.canCancel }
    val facts = listOfNotNull(title.year, title.minutes?.let { duration(it * 60_000L) }, title.genres.take(2).joinToString(", ").ifEmpty { null }).joinToString(" · ")

    val words = @Composable {
        Text(title.name, style = Type.hero, maxLines = 3, overflow = TextOverflow.Ellipsis)
        Text(facts, color = Palette.secondary, style = Type.label)
        title.availability.look?.let { (text, icon) ->
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { Icon(icon, null, Modifier.size(18.dp), Palette.text); Text(stringResource(text), style = Type.label) }
        }
        if (!m.isPhone) title.overview?.let { Text(it, maxLines = if (m.isTv) 4 else 6, overflow = TextOverflow.Ellipsis) }
        FlowRow(Modifier.padding(top = 6.dp), Arrangement.spacedBy(10.dp), Arrangement.spacedBy(10.dp)) {
            val wide = if (m.isPhone) Modifier.fillMaxWidth() else Modifier
            if (copy != null) ActionButton(stringResource(R.string.request_watch, server.label(server.of(copy.id))), { navigator.open(Page.Detail(copy.id)) }, wide.remembersFocus("watch", first = true), Icons.play, main = true)
            if (title.canRequest) ActionButton(stringResource(if (busy) R.string.request_sending else if (title.key.isFilm) R.string.request_film else R.string.request_seasons), {
                if (title.key.isFilm) ask { center.request(title.key) } else choosing = true
            }, wide.remembersFocus("request", first = copy == null), Icons.plus, main = copy == null, enabled = !busy)
            for (one in waiting) ActionButton(
                if (title.key.isFilm || one.request.seasonNumbers.isEmpty()) stringResource(R.string.request_cancel) else stringResource(R.string.request_cancel_seasons, one.request.seasonNumbers.joinToString(", ")),
                { ask { center.cancel(one.request) } }, wide.remembersFocus("cancel:${one.request.id}", first = copy == null && !title.canRequest), Icons.close, enabled = !busy,
            )
        }
        error?.let { Text(explain(it), color = Palette.progress) }
    }
    Box(Modifier.fillMaxSize()) {
        PageScroll { LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 32.dp)) {
            item("top") {
                Box(Modifier.fillMaxWidth().height(if (m.isPhone) 260.dp else if (m.isTv) 420.dp else (screen.screenHeightDp * 0.6f).coerceIn(420f, 640f).dp)) {
                    Artwork(title.backdrop ?: title.poster, screen.screenWidthDp.dp, "", Modifier.fillMaxSize().then(if (m.isPhone) Modifier else Modifier.shadeStart()).shadeBottom())
                    if (!m.isPhone) Column(Modifier.align(Alignment.BottomStart).padding(horizontal = m.margin).widthIn(max = 640.dp), Arrangement.spacedBy(8.dp)) { words() }
                }
                if (m.isPhone) Column(Modifier.padding(horizontal = m.margin), Arrangement.spacedBy(10.dp)) { words(); title.overview?.let { Text(it) } }
            }
            if (ratings.isNotEmpty()) item("ratings") { RatingsRow(ratings) }
        } }
        if (!m.isTv) RoundButton(Icons.back, stringResource(R.string.back), navigator::back, Modifier.statusBarsPadding().padding(start = m.margin, top = 12.dp), tint = Palette.background.copy(alpha = 0.6f))
    }
    if (choosing) SeasonSheet(title, onClose = { choosing = false }) { seasons -> choosing = false; ask { center.request(title.key, seasons) } }
}

/** Which seasons to ask for: all of those left, to begin with. */
@Composable
private fun SeasonSheet(title: SeerrTitle, onClose: () -> Unit, onAsk: (List<Int>) -> Unit) {
    val left = title.requestable
    var chosen by remember { mutableStateOf(left.mapTo(HashSet<Int>()) { it.seasonNumber }.toSet()) }
    SheetFrame(title.name, stringResource(R.string.request_which), onClose) { focus ->
        ActionButton(stringResource(R.string.request_send), { onAsk(chosen.sorted()) }, Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp).focusRequester(focus), main = true, enabled = chosen.isNotEmpty())
        for (season in left) {
            val number = season.seasonNumber
            SheetLine(stringResource(R.string.season_number, number), null, isOn = number in chosen) { chosen = if (number in chosen) chosen - number else chosen + number }
        }
    }
}

@Composable
fun SeerrAccountPage(app: TribuneApp, navigator: Navigator) {
    val center = app.requests
    val account by center.account.collectAsStateWithLifecycle()
    var method by rememberSaveable { mutableStateOf(RequestCenter.Method.MEDIA_SERVER) }
    // Everyone at home asks the same server, each under their own name.
    var address by rememberSaveable { mutableStateOf(app.requests(null).account.value?.address?.toString().orEmpty()) }
    var name by rememberSaveable { mutableStateOf("") }
    var secret by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<ServiceError?>(null) }
    val scope = rememberCoroutineScope()
    val isKey = method == RequestCenter.Method.KEY
    val ready = !busy && address.isNotBlank() && secret.isNotBlank() && (isKey || name.isNotBlank())
    fun connect() {
        if (!ready) return
        busy = true; error = null
        scope.launch {
            try { center.signIn(address, method, name, secret); navigator.replace(Page.Requests()) } catch (e: ServiceError) { error = e } finally { busy = false }
        }
    }
    FormPage("Seerr", navigator) {
        Text(stringResource(R.string.seerr_about), color = Palette.secondary)
        account?.let { signedIn ->
            Text(stringResource(R.string.seerr_connected, signedIn.serverName, signedIn.userName), style = Type.label)
            ActionButton(stringResource(R.string.online_disconnect), center::signOut)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (one in RequestCenter.Method.entries) Chip(
                stringResource(when (one) { RequestCenter.Method.MEDIA_SERVER -> R.string.seerr_by_server; RequestCenter.Method.SEERR -> R.string.seerr_by_account; RequestCenter.Method.KEY -> R.string.online_key }),
                one == method, { method = one; error = null }, Modifier.remembersFocus(one.name, first = one == RequestCenter.Method.MEDIA_SERVER),
            )
        }
        error?.let { Text(explain(it), color = Palette.progress) }
        Field(address, { address = it }, stringResource(R.string.seerr_address), KeyboardType.Uri)
        if (!isKey) Field(name, { name = it }, stringResource(if (method == RequestCenter.Method.SEERR) R.string.seerr_email else R.string.field_username), if (method == RequestCenter.Method.SEERR) KeyboardType.Email else KeyboardType.Text)
        Field(secret, { secret = it }, stringResource(if (isKey) R.string.online_key else R.string.field_password), KeyboardType.Password, last = true, onDone = ::connect)
        if (!isKey) Text(stringResource(R.string.seerr_password_about), color = Palette.secondary, style = Type.small)
        ActionButton(stringResource(if (busy) R.string.online_connecting else R.string.online_connect), ::connect, Modifier.fillMaxWidth(), main = true, enabled = ready)
    }
}
