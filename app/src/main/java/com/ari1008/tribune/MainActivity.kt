// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Based on Rivulet, Copyright (C) 2025-2026 Bain Gurley

package com.ari1008.tribune

import android.os.SystemClock
import android.content.Intent
import android.os.Bundle
import android.view.KeyEvent
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.ari1008.tribune.alerts.EXTRA_MATCH
import com.ari1008.tribune.sport.SportEvent
import com.ari1008.tribune.sport.SportJson
import com.ari1008.tribune.ui.Page
import com.ari1008.tribune.ui.TribuneRoot
import com.ari1008.tribune.widgets.TribuneLink
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Always dark, so the system's icons stay light.
        val bars = SystemBarStyle.dark(android.graphics.Color.TRANSPARENT)
        enableEdgeToEdge(bars, bars)
        if (savedInstanceState == null) asked(intent)
        setContent { TribuneRoot(application as TribuneApp) }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); asked(intent) }

    /** A match from its notification, or a title from a widget. */
    private fun asked(intent: Intent) {
        if (intent.action == OPEN_MUSIC) { (application as TribuneApp).asked.value = Page.Playing; return }
        TribuneLink.page(intent)?.let { (application as TribuneApp).asked.value = it; return }
        val event = intent.getStringExtra(EXTRA_MATCH)?.let { runCatching { SportJson.decodeFromString(SportEvent.serializer(), it) }.getOrNull() } ?: return
        (application as TribuneApp).asked.value = Page.Match(event)
    }

    override fun onStart() {
        super.onStart()
        (application as TribuneApp).run {
            people.came(SystemClock.elapsedRealtime(), isBusy = cast.isActive || music.isPlaying)
            catalog.refresh(); background.launch { alerts.refresh() }; background.launch { scores.cameForward() }
        }
    }

    /** While a TV plays, the keys on the side of the phone are its volume. */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val by = volumeKey(keyCode) ?: return super.onKeyDown(keyCode, event)
        (application as TribuneApp).cast.stepVolume(by)
        return true
    }

    /** Swallowed too, or the phone would show its own volume. */
    override fun onKeyUp(keyCode: Int, event: KeyEvent) = volumeKey(keyCode) != null || super.onKeyUp(keyCode, event)

    private fun volumeKey(code: Int): Int? = when (code) { KeyEvent.KEYCODE_VOLUME_UP -> 1; KeyEvent.KEYCODE_VOLUME_DOWN -> -1; else -> null }
        ?.takeIf { (application as TribuneApp).cast.volume?.canChange == true }

    override fun onStop() {
        super.onStop()
        // Whoever opens the app next may not be the one who knows the code.
        if (!isChangingConfigurations) (application as TribuneApp).run { adults.shut(); folderLock.shut(); people.left(SystemClock.elapsedRealtime()) }
    }

    companion object { const val OPEN_MUSIC = "com.ari1008.tribune.MUSIC" }
}
