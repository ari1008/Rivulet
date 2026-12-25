// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.content.Context
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioCapabilities
import com.ari1008.tribune.data.CodecProfile
import com.ari1008.tribune.data.DeviceProfile
import com.ari1008.tribune.data.DirectPlayProfile
import com.ari1008.tribune.data.ProfileCondition
import com.ari1008.tribune.data.SubtitleProfile
import com.ari1008.tribune.data.TranscodingProfile

/**
 * What this device can really play, told to the server so that it converts only what is needed: often the sound
 * alone, with the picture left as it is.
 */
@OptIn(UnstableApi::class)
fun deviceProfile(context: Context): DeviceProfile {
    val decoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.filter { !it.isEncoder }
    fun decoder(mime: String): MediaCodecInfo.CodecCapabilities? =
        decoders.firstOrNull { info -> info.supportedTypes.any { it.equals(mime, true) } }?.getCapabilitiesForType(mime)

    // A TV can also pass the sound untouched to an amplifier.
    val output = AudioCapabilities.getCapabilities(context, AudioAttributes.DEFAULT, null)
    fun plays(mime: String, encoding: Int? = null) = decoder(mime) != null || SoundDecoders.decodes(mime) || (encoding != null && output.supportsEncoding(encoding))

    val video = buildList {
        add("h264")
        if (decoder("video/hevc") != null) add("hevc")
        if (decoder("video/x-vnd.on2.vp8") != null) add("vp8")
        if (decoder("video/x-vnd.on2.vp9") != null) add("vp9")
        if (decoder("video/av01") != null) add("av1")
        if (decoder("video/mp4v-es") != null) add("mpeg4")
        if (decoder("video/mpeg2") != null) add("mpeg2video")
    }
    val surround = buildList {
        if (plays("audio/ac3", C.ENCODING_AC3)) add("ac3")
        if (plays("audio/eac3", C.ENCODING_E_AC3)) add("eac3")
    }
    val audio = listOf("aac", "mp3", "flac", "opus", "vorbis", "pcm_s16le", "pcm_s24le") + surround + buildList {
        if (plays("audio/mpeg-L2")) add("mp2")
        if (plays("audio/vnd.dts", C.ENCODING_DTS)) { add("dca"); add("dts") }
        if (plays("audio/true-hd", C.ENCODING_DOLBY_TRUEHD)) add("truehd")
    }

    fun limits(codec: String, mime: String, bits: Int): CodecProfile {
        val width = decoder(mime)?.videoCapabilities?.supportedWidths?.upper
        return CodecProfile(codec = codec, conditions = listOfNotNull(
            ProfileCondition("LessThanEqual", "VideoBitDepth", "$bits"),
            width?.let { ProfileCondition("LessThanEqual", "Width", "$it") },
        ))
    }
    val hevc10 = decoder("video/hevc")?.profileLevels.orEmpty().any { it.profile >= MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10 }

    return DeviceProfile(
        directPlayProfiles = listOf(DirectPlayProfile(
            "Video", "mp4,m4v,mov,mkv,webm,ts,mpegts,avi,flv,3gp", video.joinToString(","), audio.joinToString(","),
        )),
        transcodingProfiles = listOf(TranscodingProfile(
            videoCodec = if ("hevc" in video) "h264,hevc" else "h264", audioCodec = (listOf("aac") + surround).joinToString(","),
        )),
        codecProfiles = listOf(limits("h264", "video/avc", 8), limits("hevc", "video/hevc", if (hevc10) 10 else 8)),
        // Text is drawn here. Pictures are drawn here only when the file is read as it is, else the server draws them in.
        subtitleProfiles = listOf("subrip", "srt", "ass", "ssa", "webvtt", "vtt", "mov_text", "pgssub", "dvdsub", "dvbsub").map { SubtitleProfile(it, "Embed") } +
            listOf("srt", "subrip", "ass", "ssa", "vtt", "webvtt", "mov_text").map { SubtitleProfile(it, "External") },
    )
}
