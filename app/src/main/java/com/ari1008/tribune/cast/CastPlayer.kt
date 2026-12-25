// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.cast

import android.net.Uri
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlin.math.roundToInt

/** The TV as the system's media controls see it: the notification, the lock screen and the volume keys act on it as on a player of this device. */
@OptIn(UnstableApi::class)
class CastPlayer(private val cast: CastController) : SimpleBasePlayer(Looper.getMainLooper()) {
    init { cast.onChange = ::invalidateState }

    override fun getState(): State {
        val state = State.Builder().setAvailableCommands(COMMANDS)
        val item = cast.item ?: return state.build()
        val volume = cast.volume
        val phase = cast.phase
        val titles = buildList {
            add(entry("now", item, cast.durationMs))
            cast.next?.let { add(entry("next", it.item, it.durationMs)) }
        }
        return state.setPlaylist(titles).setCurrentMediaItemIndex(0)
            .setContentPositionMs { cast.positionMs }
            .setPlayWhenReady(phase != CastController.Phase.PAUSED && phase != CastController.Phase.ENDED && phase != CastController.Phase.FAILED, Player.PLAY_WHEN_READY_CHANGE_REASON_REMOTE)
            .setPlaybackState(when (phase) {
                CastController.Phase.PLAYING, CastController.Phase.PAUSED -> Player.STATE_READY
                CastController.Phase.ENDED -> Player.STATE_ENDED
                CastController.Phase.FAILED -> Player.STATE_IDLE
                else -> Player.STATE_BUFFERING
            })
            .setDeviceInfo(DeviceInfo.Builder(if (volume?.canChange == true) DeviceInfo.PLAYBACK_TYPE_REMOTE else DeviceInfo.PLAYBACK_TYPE_LOCAL).setMaxVolume(VOLUME_STEPS).build())
            .setDeviceVolume(((volume?.level ?: 0f) * VOLUME_STEPS).roundToInt()).setIsDeviceMuted(volume?.isMuted ?: false)
            .build()
    }

    private fun entry(id: String, item: CastItem, durationMs: Long): MediaItemData {
        val about = MediaMetadata.Builder().setTitle(item.title).setArtist(item.subtitle).setArtworkUri(item.artwork?.let(Uri::parse)).build()
        return MediaItemData.Builder(id).setMediaItem(MediaItem.Builder().setMediaId(id).setMediaMetadata(about).build()).setMediaMetadata(about)
            .setDurationUs(if (durationMs > 0 && !item.isLive) durationMs * 1_000 else C.TIME_UNSET).setIsSeekable(!item.isLive).setIsDynamic(item.isLive).build()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean) = done { if (playWhenReady) cast.resume() else cast.pause() }
    override fun handleStop() = done { cast.stop() }
    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int) =
        done { if (mediaItemIndex == 1) cast.playNext() else cast.seekTo(if (positionMs == C.TIME_UNSET) 0 else positionMs) }
    override fun handleSetDeviceVolume(deviceVolume: Int, flags: Int) = done { cast.changeVolume(deviceVolume / VOLUME_STEPS.toFloat()) }
    override fun handleIncreaseDeviceVolume(flags: Int) = done { cast.stepVolume(1) }
    override fun handleDecreaseDeviceVolume(flags: Int) = done { cast.stepVolume(-1) }
    override fun handleSetDeviceMuted(muted: Boolean, flags: Int) = done { cast.mute(muted) }

    private fun done(what: () -> Unit): ListenableFuture<*> { what(); return Futures.immediateVoidFuture() }

    private companion object {
        const val VOLUME_STEPS = 20
        val COMMANDS: Player.Commands = Player.Commands.Builder().addAll(
            Player.COMMAND_PLAY_PAUSE, Player.COMMAND_STOP, Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM, Player.COMMAND_SEEK_BACK, Player.COMMAND_SEEK_FORWARD,
            Player.COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, Player.COMMAND_SEEK_TO_NEXT, Player.COMMAND_GET_CURRENT_MEDIA_ITEM, Player.COMMAND_GET_TIMELINE, Player.COMMAND_GET_METADATA,
            Player.COMMAND_GET_DEVICE_VOLUME, Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS, Player.COMMAND_ADJUST_DEVICE_VOLUME_WITH_FLAGS,
        ).build()
    }
}
