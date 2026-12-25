// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.music

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.ari1008.tribune.R
import com.ari1008.tribune.TribuneApp
import com.ari1008.tribune.data.MediaServer
import com.ari1008.tribune.data.Picture
import com.ari1008.tribune.data.Playlist
import com.ari1008.tribune.data.Song
import com.ari1008.tribune.data.asTitle
import com.ari1008.tribune.downloads.DownloadState
import com.ari1008.tribune.live.NameSheet
import com.ari1008.tribune.live.SheetFrame
import com.ari1008.tribune.live.SheetLine
import com.ari1008.tribune.player.clock
import com.ari1008.tribune.ui.Artwork
import com.ari1008.tribune.ui.Icons
import com.ari1008.tribune.ui.LocalMetrics
import com.ari1008.tribune.ui.Navigator
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.Palette
import com.ari1008.tribune.ui.Pressable
import com.ari1008.tribune.ui.ProgressLine
import com.ari1008.tribune.ui.RoundButton
import com.ari1008.tribune.ui.Type
import com.ari1008.tribune.ui.explain
import com.ari1008.tribune.ui.rememberDownload
import com.ari1008.tribune.ui.rememberLoaded
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** An album, an artist or a playlist in a grid. */
@Composable
fun CoverCard(name: String, about: String?, picture: Picture?, modifier: Modifier = Modifier, isRound: Boolean = false, spot: Modifier = Modifier, icon: ImageVector = Icons.note, onClick: () -> Unit) {
    val m = LocalMetrics.current
    Column(modifier) {
        Pressable(onClick, Modifier.fillMaxWidth().aspectRatio(1f).then(spot), if (isRound) CircleShape else RoundedCornerShape(10.dp), label = listOfNotNull(name, about).joinToString(", ")) { Cover(picture, Modifier.fillMaxSize(), icon) }
        Spacer(Modifier.height(8.dp))
        val align = if (isRound) TextAlign.Center else TextAlign.Start
        Text(name, Modifier.fillMaxWidth(), style = if (m.isPhone) Type.small else Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = align)
        if (about != null) Text(about, Modifier.fillMaxWidth(), Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = align)
    }
}

/** A note stands for a cover the server does not have. */
@Composable
fun Cover(picture: Picture?, modifier: Modifier, icon: ImageVector = Icons.note) {
    if (picture != null) Artwork(picture, LocalMetrics.current.poster, "", modifier)
    else Box(modifier.background(Palette.raised), Alignment.Center) { Icon(icon, null, Modifier.fillMaxSize(0.36f), Palette.secondary) }
}

/** One song of a list. [number] takes the place of its cover, on the page of an album. */
@Composable
fun SongLine(app: TribuneApp, song: Song, navigator: Navigator, number: String? = null, hidesArtist: String? = null, spot: Modifier = Modifier, onPlay: () -> Unit) {
    var asking by remember { mutableStateOf(false) }
    val isCurrent by remember(song.id) { derivedStateOf { app.music.song?.id == song.id } }
    val playing = stringResource(R.string.music_playing)
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Pressable(onPlay, Modifier.weight(1f).then(spot).then(if (isCurrent) Modifier.semantics { stateDescription = playing } else Modifier), grows = false, onLongClick = { asking = true }) {
            Row(Modifier.fillMaxWidth().padding(start = 6.dp, top = 7.dp, end = 12.dp, bottom = 7.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                if (number != null) Box(Modifier.width(30.dp), Alignment.Center) {
                    if (isCurrent) Icon(Icons.volume, null, Modifier.size(20.dp), Palette.progress) else Text(number, color = Palette.secondary, style = Type.label)
                } else Box(Modifier.size(46.dp).clip(RoundedCornerShape(6.dp))) {
                    Cover(song.picture, Modifier.fillMaxSize())
                    if (isCurrent) Box(Modifier.fillMaxSize().background(Color(0x99000000)), Alignment.Center) { Icon(Icons.volume, null, Modifier.size(22.dp), Palette.text) }
                }
                Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
                    Text(song.name, color = if (isCurrent) Palette.progress else Palette.text, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    val about = listOfNotNull(song.artist?.takeIf { it != hidesArtist }, song.album.takeIf { number == null }).joinToString(" · ")
                    if (about.isNotEmpty()) Text(about, color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                Marks(app, song)
                if (song.durationMs > 0) Text(clock(song.durationMs), color = Palette.secondary, style = Type.small)
            }
        }
        RoundButton(Icons.more, stringResource(R.string.music_more, song.name), { asking = true }, tint = Color.Transparent)
    }
    if (asking) SongSheet(app, song, navigator) { asking = false }
}

@Composable
private fun Marks(app: TribuneApp, song: Song) {
    val all = app.downloads.all.collectAsStateWithLifecycle()
    val isHere by remember(song.id) { derivedStateOf { all.value.any { it.title.id == song.id && it.state == DownloadState.DONE && it.owner == app.downloads.owner(app.server.value, song.id) } } }
    if (song.favorite) Icon(Icons.heart, stringResource(R.string.music_favorite), Modifier.size(16.dp), Palette.progress)
    if (isHere) Icon(Icons.downloaded, stringResource(R.string.downloaded), Modifier.size(16.dp), Palette.secondary)
}

private enum class SongAsk { NOTHING, PLAYLIST, NAME }

/** What can be done with a song. In the queue, [queued] is its place there. */
@Composable
fun SongSheet(app: TribuneApp, song: Song, navigator: Navigator, queued: Int? = null, onClose: () -> Unit) {
    var asking by remember { mutableStateOf(SongAsk.NOTHING) }
    if (asking != SongAsk.NOTHING) return PlaylistSheet(app, song.id, { listOf(song) }, onClose)
    val music = app.music
    val add = rememberDownload(app)
    val downloads by app.downloads.all.collectAsStateWithLifecycle()
    val server by app.server.collectAsStateWithLifecycle()
    val kept = downloads.firstOrNull { it.title.id == song.id && it.owner == app.downloads.owner(server, song.id) }
    var favorite by remember(song.id, song.favorite) { mutableStateOf(song.favorite) }
    SheetFrame(song.name, listOfNotNull(song.artist, song.album).joinToString(" · ").ifEmpty { null }, onClose) { first ->
        if (queued == null) {
            SheetLine(stringResource(R.string.music_play_next), Icons.next, Modifier.focusRequester(first)) { music.add(listOf(song), next = true); onClose() }
            SheetLine(stringResource(R.string.music_play_last), Icons.list) { music.add(listOf(song), next = false); onClose() }
        } else {
            SheetLine(stringResource(R.string.music_up), Icons.up, Modifier.focusRequester(first)) { music.move(queued, -1) }
            SheetLine(stringResource(R.string.music_down), Icons.down) { music.move(queued, 1) }
            SheetLine(stringResource(R.string.music_unqueue), Icons.minus) { music.remove(queued); onClose() }
        }
        SheetLine(stringResource(if (favorite) R.string.music_unlike else R.string.music_like), Icons.heart, isOn = favorite) {
            val before = favorite
            favorite = !favorite
            music.like(song.copy(favorite = before)) { if (it) app.server.value?.changed() else favorite = before }
        }
        SheetLine(stringResource(R.string.music_to_playlist), Icons.plus) { asking = SongAsk.PLAYLIST }
        if (!LocalMetrics.current.isTv) {
            if (kept == null) SheetLine(stringResource(R.string.download), Icons.download) { add(listOf(song.asTitle()), null); onClose() }
            else SheetLine(stringResource(R.string.music_undownload), Icons.delete) { app.downloads.remove(listOf(kept.id)); onClose() }
        }
        song.albumId?.let { id -> if (navigator.top != Page.Album(id)) SheetLine(stringResource(R.string.music_to_album), Icons.library) { onClose(); navigator.open(Page.Album(id)) } }
        song.artistId?.let { id -> if (navigator.top != Page.Artist(id)) SheetLine(stringResource(R.string.music_to_artist), Icons.person) { onClose(); navigator.open(Page.Artist(id)) } }
    }
}

/** Puts songs in a playlist, or in a new one. A playlist only takes the songs of its own server, which is the one of [near]. */
@Composable
fun PlaylistSheet(app: TribuneApp, near: String, songs: suspend () -> List<Song>, onClose: () -> Unit) {
    val server = app.server.collectAsStateWithLifecycle().value?.of(near) ?: return
    var naming by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<Throwable?>(null) }
    var isBusy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    fun put(how: suspend (MediaServer, List<String>) -> Unit) {
        if (isBusy) return
        isBusy = true
        scope.launch {
            try { how(server, songs().map { it.id }); onClose() } catch (e: CancellationException) { throw e } catch (e: Exception) { error = e; naming = false }
            isBusy = false
        }
    }
    if (naming) return NameSheet(stringResource(R.string.music_new_playlist), null, "", stringResource(R.string.music_playlist_name), onClose = onClose) { name -> put { s, ids -> s.music.create(name, ids) } }
    val lists = rememberLoaded(server, "music:lists") { server.music.libraries().flatMap { server.music.playlists(it) }.distinctBy(Playlist::id) }
    SheetFrame(stringResource(R.string.music_to_playlist), (error ?: lists.error)?.let { explain(it) }, onClose) { first ->
        SheetLine(stringResource(R.string.music_new_playlist), Icons.plus, Modifier.focusRequester(first)) { naming = true }
        for (list in lists.value.orEmpty().filter { !it.isSmart }) SheetLine(list.name, Icons.list) { put { s, ids -> s.music.addTo(list.id, ids) } }
    }
}

/** What plays, under the pages. Opens its own page. */
@Composable
fun MusicBar(app: TribuneApp, modifier: Modifier = Modifier, onOpen: () -> Unit) {
    val music = app.music
    val song = music.song ?: return
    Column(modifier.fillMaxWidth().background(Palette.raised)) {
        ProgressLine(if (music.durationMs > 0) music.positionMs.toFloat() / music.durationMs else 0f, Modifier.height(2.dp))
        Row(Modifier.padding(horizontal = if (LocalMetrics.current.isTv) LocalMetrics.current.margin else 0.dp), verticalAlignment = Alignment.CenterVertically) {
            Pressable(onOpen, Modifier.weight(1f), RoundedCornerShape(6.dp), grows = false) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), Arrangement.spacedBy(12.dp), Alignment.CenterVertically) {
                    Cover(song.picture, Modifier.size(42.dp).clip(RoundedCornerShape(6.dp)))
                    Column {
                        Text(song.name, style = Type.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        val problem = music.error
                        Text(if (problem != null) explain(problem) else song.artist.orEmpty(), color = Palette.secondary, style = Type.small, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
            RoundButton(if (music.isPlaying) Icons.pause else Icons.play, stringResource(if (music.isPlaying) R.string.pause else R.string.play), music::toggle, tint = Color.Transparent)
            RoundButton(Icons.next, stringResource(R.string.music_next), music::next, tint = Color.Transparent)
            RoundButton(Icons.close, stringResource(R.string.music_stop), music::stop, Modifier.padding(end = 6.dp), tint = Color.Transparent)
        }
    }
}
