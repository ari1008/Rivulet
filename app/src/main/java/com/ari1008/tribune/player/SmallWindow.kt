// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune.player

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.os.Build
import android.util.Rational
import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.annotation.RequiresApi
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.core.app.PictureInPictureModeChangedInfo
import androidx.core.util.Consumer
import androidx.media3.common.VideoSize
import com.ari1008.tribune.ui.LocalMetrics

/** The picture in a corner while another app is used. */
class SmallWindow(val isOpen: Boolean, val open: (() -> Unit)?)

/** Going home while something plays leaves it in a corner. Not on a TV, where Home means one is done. */
@Composable
fun rememberSmallWindow(isPlaying: Boolean, size: VideoSize): SmallWindow {
    val activity = LocalActivity.current as? ComponentActivity
    val able = remember {
        Build.VERSION.SDK_INT >= 26 && activity?.packageManager?.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) == true
    }
    if (activity == null || !able || LocalMetrics.current.isTv || Build.VERSION.SDK_INT < 26) return remember { SmallWindow(false, null) }

    var isOpen by remember { mutableStateOf(activity.isInPictureInPictureMode) }
    val wanted by rememberUpdatedState(isPlaying)
    val shape by rememberUpdatedState(size)
    fun open() { runCatching { activity.enterPictureInPictureMode(params(shape, wanted)) } }
    LaunchedEffect(isPlaying, size) { runCatching { activity.setPictureInPictureParams(params(size, isPlaying)) } }
    DisposableEffect(activity) {
        val changed = Consumer<PictureInPictureModeChangedInfo> { isOpen = it.isInPictureInPictureMode }
        // From Android 12 the system does it by itself, and more smoothly.
        val leaving = Runnable { if (wanted && Build.VERSION.SDK_INT < 31) open() }
        activity.addOnPictureInPictureModeChangedListener(changed)
        activity.addOnUserLeaveHintListener(leaving)
        onDispose {
            activity.removeOnPictureInPictureModeChangedListener(changed)
            activity.removeOnUserLeaveHintListener(leaving)
            runCatching { activity.setPictureInPictureParams(params(shape, false)) }
        }
    }
    return SmallWindow(isOpen, ::open)
}

@RequiresApi(26)
private fun params(size: VideoSize, enters: Boolean): PictureInPictureParams {
    // Android refuses a window longer than 2.39 to 1.
    val wide = if (size.width > 0 && size.height > 0) (size.width * size.pixelWidthHeightRatio / size.height).coerceIn(0.42f, 2.38f) else 16f / 9
    return PictureInPictureParams.Builder().setAspectRatio(Rational((wide * 1000).toInt(), 1000))
        .apply { if (Build.VERSION.SDK_INT >= 31) setAutoEnterEnabled(enters).setSeamlessResizeEnabled(true) }.build()
}
